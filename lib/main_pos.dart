import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FnsPosApp());
}

class FnsPosApp extends StatelessWidget {
  const FnsPosApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: "FNS TRADER'S POS",
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087A4B)), useMaterial3: true),
    home: const PosWebsiteScreen(),
  );
}

class PosWebsiteScreen extends StatefulWidget {
  const PosWebsiteScreen({super.key});
  @override
  State<PosWebsiteScreen> createState() => _PosWebsiteScreenState();
}

class _PosWebsiteScreenState extends State<PosWebsiteScreen> with WidgetsBindingObserver {
  late final WebViewController controller;
  bool loading = true;
  bool printerConnected = false;
  String? savedPrinterMac;
  String? savedPrinterName;
  bool printerBusy = false;
  DateTime? _lastThermalPrintStartedAt;
  Timer? _printerKeepAliveTimer;
  bool _appInForeground = true;
  String? error;
  static const posUrl = "https://sheraz3738.github.io/FNS-TRADER-S-/pos/";

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFF4F8F5))
      ..addJavaScriptChannel('FnsPrinter', onMessageReceived: _handlePrinterMessage)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) { if (mounted) setState(() { loading = true; error = null; }); },
        onPageFinished: (_) async { if (mounted) setState(() => loading = false); await _installPrinterPanel(); await _restorePrinterConnection(); },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) setState(() { loading = false; error = e.description; });
        },
      ))
      ..loadRequest(Uri.parse(posUrl));
  }


  Future<void> _sendToPage(Map<String, dynamic> data) async {
    final encoded = jsonEncode(data);
    await controller.runJavaScript('window.fnsPrinterResult && window.fnsPrinterResult($encoded);');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInForeground = state == AppLifecycleState.resumed;
    if (_appInForeground) {
      _restorePrinterConnection();
    } else {
      _printerKeepAliveTimer?.cancel();
      _printerKeepAliveTimer = null;
    }
  }

  void _startPrinterKeepAlive() {
    _printerKeepAliveTimer?.cancel();
    if (!_appInForeground || savedPrinterMac == null || savedPrinterMac!.isEmpty) return;
    // Keep the SPP session alive while POS is open; reconnect if the printer drops.
    _printerKeepAliveTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!mounted || !_appInForeground || printerBusy || savedPrinterMac == null || savedPrinterMac!.isEmpty) return;
      try {
        final connected = await PrintBluetoothThermal.connectionStatus;
        if (!connected && await PrintBluetoothThermal.bluetoothEnabled) {
          final ok = await PrintBluetoothThermal.connect(macPrinterAddress: savedPrinterMac!).timeout(
            const Duration(seconds: 20), onTimeout: () => false,
          );
          printerConnected = ok;
          if (ok) {
            await _sendToPage({'connected': true, 'message': 'Bluetooth printer automatically reconnect ho gaya.'});
          } else {
            await _sendToPage({'connected': false, 'message': 'Printer ka connection toot gaya; dobara connect karne ki koshish ho rahi hai.'});
          }
        } else {
          printerConnected = connected;
        }
      } catch (_) {
        printerConnected = false;
      }
    });
  }

  @override
  void dispose() {
    _printerKeepAliveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _restorePrinterConnection() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mac = prefs.getString('fns_pos_printer_mac');
      savedPrinterMac = mac; savedPrinterName = prefs.getString('fns_pos_printer_name');
      if (mac == null || mac.isEmpty || !await PrintBluetoothThermal.bluetoothEnabled) return;
      var connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) connected = await PrintBluetoothThermal.connect(macPrinterAddress: mac).timeout(const Duration(seconds: 20), onTimeout: () => false);
      printerConnected = connected;
      if (connected) _startPrinterKeepAlive();
      if (mounted) await _sendToPage({'connected': connected, 'message': connected ? 'Saved printer dobara connect ho gaya.' : 'Saved printer reconnect nahi hua. Find Paired Printer se try karein.'});
    } catch (_) { printerConnected = false; }
  }

  Future<bool> _ensurePrinterConnected() async {
    var connected = await PrintBluetoothThermal.connectionStatus;
    if (connected) { printerConnected = true; return true; }
    if (!await PrintBluetoothThermal.bluetoothEnabled) return false;
    final scanPermission = await Permission.bluetoothScan.request();
    final connectPermission = await Permission.bluetoothConnect.request();
    if (!scanPermission.isGranted || !connectPermission.isGranted) return false;
    String? mac = savedPrinterMac;
    String? name = savedPrinterName;
    if (mac == null || mac.isEmpty) {
      final paired = await PrintBluetoothThermal.pairedBluetooths.timeout(
        const Duration(seconds: 12), onTimeout: () => <BluetoothInfo>[],
      );
      BluetoothInfo? selected;
      for (final device in paired) {
        if (device.name.trim().toLowerCase() == 'bluetooth printer') { selected = device; break; }
      }
      if (selected == null && paired.length == 1) selected = paired.first;
      if (selected == null) return false;
      mac = selected.macAdress;
      name = selected.name;
    }
    connected = await PrintBluetoothThermal.connect(macPrinterAddress: mac).timeout(
      const Duration(seconds: 20), onTimeout: () => false,
    );
    if (connected) {
      savedPrinterMac = mac;
      savedPrinterName = name ?? 'Bluetooth Printer';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('fns_pos_printer_mac', mac);
      await prefs.setString('fns_pos_printer_name', savedPrinterName!);
      _startPrinterKeepAlive();
    }
    printerConnected = connected;
    return connected;
  }

  Future<void> _installPrinterPanel() async {
    const script = r"""
(function(){
 if(document.getElementById('nativePrinterPanel')) return;
 const section=document.getElementById('settings'); if(!section) return;
 const panel=document.createElement('div'); panel.id='nativePrinterPanel';
 panel.style.cssText='background:#fff;border:1px solid #e4ece7;border-radius:15px;padding:18px;margin:16px 0';
 panel.innerHTML='<h3 style="margin:0 0 10px;color:#17251f">Bluetooth Thermal Printer (80mm)</h3><p id="fnsPrinterStatus" style="color:#6d7c74;margin:0 0 12px">Printer abhi connect nahi hai.</p><div style="display:flex;gap:8px;flex-wrap:wrap"><button class="soft" id="fnsScanPrinter">Find Paired Printer</button><button class="primary" id="fnsTestPrinter" disabled>Test Print</button><button class="ghost" id="fnsDisconnectPrinter" disabled>Disconnect</button></div><div id="fnsPrinterList" style="margin-top:12px"></div><small style="display:block;color:#6d7c74;margin-top:10px">Pehle Android Settings → Bluetooth mein printer pair karein. Phir yahan Find Paired Printer dabayein.</small>';
 section.appendChild(panel);
 document.getElementById('fnsScanPrinter').onclick=()=>FnsPrinter.postMessage(JSON.stringify({action:'list'}));
 document.getElementById('fnsTestPrinter').onclick=()=>FnsPrinter.postMessage(JSON.stringify({action:'test'}));
 document.getElementById('fnsDisconnectPrinter').onclick=()=>FnsPrinter.postMessage(JSON.stringify({action:'disconnect'}));
 window.fnsPrinterDevices=function(devices){
  const box=document.getElementById('fnsPrinterList'); if(!box)return; box.innerHTML='';
  if(!devices.length){box.textContent='Koi paired Bluetooth device nahi mila. Android Settings mein printer pair karein.';return;}
  devices.forEach(function(d){const b=document.createElement('button');b.className='soft';b.style.cssText='display:block;width:100%;text-align:left;margin:6px 0';b.textContent=d.name+' ('+d.mac+') — Connect';b.setAttribute('data-fns-connect','1');b.onclick=function(){document.getElementById('fnsPrinterStatus').textContent='Connecting to '+d.name+'...';b.disabled=true;FnsPrinter.postMessage(JSON.stringify({action:'connect',mac:d.mac,name:d.name}));};box.appendChild(b);});
 };
 window.fnsPrinterResult=function(r){
  const status=document.getElementById('fnsPrinterStatus'); if(status)status.textContent=r.message||'';
  const test=document.getElementById('fnsTestPrinter'),disc=document.getElementById('fnsDisconnectPrinter');
  if(test)test.disabled=!r.connected;if(disc)disc.disabled=!r.connected;
  document.querySelectorAll('[data-fns-connect]').forEach(function(b){b.disabled=!!r.busy;});
  if(r.devices)window.fnsPrinterDevices(r.devices);
 };
 const oldPrintBill=window.printBill;
 window.printBill=function(format){
  if(format==='thermal'){
   const root=document.querySelector('#invoiceContent .receipt');
   if(!root){FnsPrinter.postMessage(JSON.stringify({action:'printReceipt',text:document.getElementById('invoiceContent')?.innerText||''}));return;}
   const cells=(selector)=>Array.from(root.querySelectorAll(selector)).map(x=>(x.innerText||x.textContent||'').trim());
   const meta=cells('.receipt-meta > div');
   const rows=Array.from(root.querySelectorAll('.receipt-item')).map(table=>{
    const trs=Array.from(table.querySelectorAll('tbody tr'));
    const name=(trs[0]?.innerText||'Item').trim();
    const values=Array.from(trs[2]?.querySelectorAll('td')||[]).map(td=>(td.innerText||td.textContent||'').trim());
    return [name,...values];
   });
   const totals=cells('.receipt-total > *');
   const head=root.querySelector('.receipt-head');
   const logo=head?.querySelector('img')?.src||'';
   FnsPrinter.postMessage(JSON.stringify({action:'printReceipt',structured:true,business:head?.querySelector('h2')?.innerText||"FNS TRADERS",address:head?.children[2]?.innerText||'',phone:head?.children[3]?.innerText||'',tagline:head?.querySelector('b')?.innerText||'',logo,meta,rows,totals,footer:root.querySelector('.receipt-foot')?.innerText||''}));
  }
  else if(oldPrintBill){oldPrintBill(format);}else{window.print();}
 };
})();
""";
    try { await controller.runJavaScript(script); } catch (_) {}
  }

  Future<void> _handlePrinterMessage(JavaScriptMessage message) async {
    try {
      final data = jsonDecode(message.message) as Map<String, dynamic>;
      final action = data['action']?.toString() ?? '';
      if (action == 'list') {
        final scanPermission = await Permission.bluetoothScan.request();
        final permission = await Permission.bluetoothConnect.request();
        if (!scanPermission.isGranted || !permission.isGranted) { await _sendToPage({'connected': printerConnected, 'message': 'Bluetooth permission allow karein, phir dobara scan karein.'}); return; }
        if (!await PrintBluetoothThermal.bluetoothEnabled) { await _sendToPage({'connected': printerConnected, 'message': 'Mobile ka Bluetooth ON karein.'}); return; }
        final paired = await PrintBluetoothThermal.pairedBluetooths;
        final devices = paired.map((d) => {'name': d.name, 'mac': d.macAdress}).toList();
        await _sendToPage({'connected': printerConnected, 'message': 'Paired devices: ' + devices.length.toString(), 'devices': devices});
      } else if (action == 'connect') {
        final scanPermission = await Permission.bluetoothScan.request();
        final permission = await Permission.bluetoothConnect.request();
        if (!scanPermission.isGranted || !permission.isGranted) { await _sendToPage({'connected': false, 'message': 'Bluetooth permission allow nahi hui.'}); return; }
        if (printerBusy) return;
        printerBusy = true;
        await _sendToPage({'connected': printerConnected, 'busy': true, 'message': 'Connecting to ' + (data['name'] ?? 'printer').toString() + '...'});
        var ok = await PrintBluetoothThermal.connectionStatus;
        if (!ok) ok = await PrintBluetoothThermal.connect(macPrinterAddress: data['mac'].toString()).timeout(const Duration(seconds: 20), onTimeout: () => false);
        printerConnected = ok;
        if (ok) {
          savedPrinterMac = data['mac'].toString(); savedPrinterName = (data['name'] ?? 'Bluetooth Printer').toString();
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('fns_pos_printer_mac', savedPrinterMac!); await prefs.setString('fns_pos_printer_name', savedPrinterName!);
          _startPrinterKeepAlive();
        }
        printerBusy = false;
        await _sendToPage({'connected': ok, 'busy': false, 'message': ok ? 'Printer connect ho gaya aur save bhi ho gaya.' : 'Printer connect nahi hua. Printer ON aur paired hona chahiye.'});
      } else if (action == 'disconnect') {
        _printerKeepAliveTimer?.cancel(); _printerKeepAliveTimer = null;
        await PrintBluetoothThermal.disconnect; printerConnected = false; savedPrinterMac = null; savedPrinterName = null;
        final prefs = await SharedPreferences.getInstance(); await prefs.remove('fns_pos_printer_mac'); await prefs.remove('fns_pos_printer_name');
        await _sendToPage({'connected': false, 'message': 'Printer disconnect ho gaya. Auto reconnect band kar diya gaya.'});
      } else if (action == 'test') {
        try { await PrintBluetoothThermal.disconnect; } catch (_) {}
        final mac = savedPrinterMac;
        if (mac == null || mac.isEmpty) { await _sendToPage({'connected': false, 'message': 'Saved printer address nahi mila. Find Paired Printer se dobara connect karein.'}); return; }
        final reconnected = await PrintBluetoothThermal.connect(macPrinterAddress: mac).timeout(const Duration(seconds: 20), onTimeout: () => false);
        if (!reconnected) { printerConnected = false; await _sendToPage({'connected': false, 'message': 'Printer ka Bluetooth session dobara connect nahi hua. Printer ko OFF/ON karke reconnect karein.'}); return; }
        printerConnected = true;
        await Future.delayed(const Duration(milliseconds: 500));
        final testBytes = <int>[0x1B, 0x40, 0x1B, 0x61, 0x01, ...'FNS TRADERS\n'.codeUnits, ...'POS PRINTER TEST\n'.codeUnits, ...'Black Copper M80-LL\n'.codeUnits, 0x1B, 0x61, 0x00, ...'Bluetooth data OK\n\n\n'.codeUnits];
        var ok = true;
        for (var offset = 0; offset < testBytes.length; offset += 64) {
          final end = (offset + 64 < testBytes.length) ? offset + 64 : testBytes.length;
          final sent = await PrintBluetoothThermal.writeBytes(testBytes.sublist(offset, end)).timeout(const Duration(seconds: 10), onTimeout: () => false);
          if (!sent) { ok = false; break; }
          await Future.delayed(const Duration(milliseconds: 80));
        }
        await _sendToPage({'connected': printerConnected, 'message': ok ? 'Test data printer ko bhej diya gaya.' : 'Printer ko data send nahi hua. Bluetooth session dobara check karein.'});
      } else if (action == 'printReceipt') {
        final printStartedAt = DateTime.now();
        if (printerBusy || (_lastThermalPrintStartedAt != null && printStartedAt.difference(_lastThermalPrintStartedAt!) < const Duration(seconds: 4))) {
          await _sendToPage({'connected': printerConnected, 'busy': true, 'message': 'Print pehle se process ho raha hai; duplicate request rok di gayi.'});
          return;
        }
        printerBusy = true;
        _lastThermalPrintStartedAt = printStartedAt;
        try {
          if (!await _ensurePrinterConnected()) {
            await _sendToPage({'connected': false, 'busy': false, 'message': 'Printer connected nahi hai. Settings mein connect karein.'});
            return;
          }
          Uint8List logoBytes = Uint8List(0);
          final logoUri = (data['logo'] ?? '').toString();
          if (logoUri.isNotEmpty) {
            try {
              if (logoUri.startsWith('data:image/')) {
                final comma = logoUri.indexOf(',');
                if (comma < 0) throw const FormatException('Invalid logo data URI');
                logoBytes = base64Decode(logoUri.substring(comma + 1));
              } else {
                final resolved = logoUri.startsWith('http') ? Uri.parse(logoUri) : Uri.parse(posUrl).resolve(logoUri);
                logoBytes = (await NetworkAssetBundle(resolved).load('')).buffer.asUint8List();
              }
            } catch (_) {}
          }
          if (logoBytes.isEmpty) {
            try { logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List(); } catch (_) {}
          }
          final pdf = pw.Document();
          final business = (data['business'] ?? "SHERAZ MEDICAL & GENERAL STORE").toString();
          final address = (data['address'] ?? '').toString();
          final phone = (data['phone'] ?? '').toString();
          final tagline = (data['tagline'] ?? '').toString();
          final meta = (data['meta'] as List? ?? const []).map((v) => v.toString().trim()).where((v) => v.isNotEmpty).toList();
          final rows = (data['rows'] as List? ?? const []);
          final totals = (data['totals'] as List? ?? const []).map((v) => v.toString().trim()).where((v) => v.isNotEmpty).toList();
          final footer = (data['footer'] ?? '').toString().split('\n').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
          final receiptRows = <pw.Widget>[];
          for (var i = 0; i < rows.length; i++) {
            final row = (rows[i] as List).map((v) => v.toString().trim()).toList();
            final name = row.isNotEmpty ? row[0] : 'Item';
            final qty = row.length > 1 ? row[1] : '0';
            final retail = row.length > 2 ? row[2] : '0';
            final rate = row.length > 3 ? row[3] : '0';
            final tax = row.length > 4 ? row[4] : '0';
            final discount = row.length > 5 ? row[5] : '0%';
            final amount = row.length > 6 ? row[6] : '0';
            receiptRows.add(pw.Container(
              width: double.infinity,
              margin: const pw.EdgeInsets.only(bottom: 5),
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                pw.Padding(padding: const pw.EdgeInsets.all(4), child: pw.Text(name, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9))),
                pw.TableHelper.fromTextArray(
                  headers: ['QTY', 'RETAIL', 'RATE', 'TAX', 'DISC.%', 'AMOUNT'],
                  data: [[qty, retail, rate, tax, discount, amount]],
                  border: pw.TableBorder.all(width: 0.7),
                  headerStyle: pw.TextStyle(fontSize: 6, fontWeight: pw.FontWeight.bold),
                  cellStyle: const pw.TextStyle(fontSize: 6),
                  cellAlignment: pw.Alignment.center,
                  cellPadding: const pw.EdgeInsets.symmetric(horizontal: 1, vertical: 4),
                ),
              ]),
            ));
          }
          pdf.addPage(pw.MultiPage(
            pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 250 * PdfPageFormat.mm, marginAll: 7),
            margin: const pw.EdgeInsets.all(7),
            build: (_) => [
              if (logoBytes.isNotEmpty) pw.Center(child: pw.Image(pw.MemoryImage(logoBytes), height: 48, fit: pw.BoxFit.contain)),
              pw.Center(child: pw.Text(business, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11))),
              if (address.isNotEmpty) pw.Center(child: pw.Text(address, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
              if (phone.isNotEmpty) pw.Center(child: pw.Text(phone, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
              if (tagline.isNotEmpty) pw.Center(child: pw.Text(tagline, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7))),
              pw.Divider(thickness: 1),
              pw.Container(width: double.infinity, padding: const pw.EdgeInsets.all(5), decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.7)), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                for (final line in meta) pw.Text(line, style: const pw.TextStyle(fontSize: 8)),
              ])),
              pw.SizedBox(height: 5),
              ...receiptRows,
              pw.Divider(thickness: 1),
              pw.Align(alignment: pw.Alignment.centerRight, child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                for (final line in totals) pw.Text(line, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
              ])),
              pw.SizedBox(height: 8),
              pw.Center(child: pw.Text(footer.join('\n'), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
              if (tagline.isNotEmpty) pw.SizedBox(height: 3),
              pw.Center(child: pw.Text('Thank you for shopping with us!', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8))),
            ],
          ));
          final profile = await CapabilityProfile.load();
          final generator = Generator(PaperSize.mm80, profile);
          var ok = true;
          await for (final page in Printing.raster(await pdf.save(), dpi: 203)) {
            final rasterImage = page.asImage();
            final resized = img.copyResize(rasterImage, width: 576);
            // Trim the blank tail of the fixed-height PDF page before thermal printing.
            var lastInkRow = -1;
            scanRows:
            for (var y = resized.height - 1; y >= 0; y--) {
              for (var x = 0; x < resized.width; x += 2) {
                final px = resized.getPixel(x, y);
                // Transparent PDF background is not printable ink. Ignoring
                // alpha prevents the fixed-height PDF tail feeding blank paper.
                if (px.a > 10 && (px.r < 245 || px.g < 245 || px.b < 245)) {
                  lastInkRow = y;
                  break scanRows;
                }
              }
            }
            final cropHeight = (lastInkRow < 0 ? 1 : lastInkRow + 12).clamp(1, resized.height).toInt();
            final receiptImage = img.copyCrop(resized, x: 0, y: 0, width: resized.width, height: cropHeight);
            final pageBytes = <int>[]..addAll(generator.image(receiptImage, align: PosAlign.center))..addAll(generator.feed(1));
            for (var offset = 0; offset < pageBytes.length; offset += 512) {
              final packetEnd = (offset + 512 < pageBytes.length) ? offset + 512 : pageBytes.length;
              final sent = await PrintBluetoothThermal.writeBytes(pageBytes.sublist(offset, packetEnd)).timeout(const Duration(seconds: 12), onTimeout: () => false);
              if (!sent) { ok = false; break; }
              await Future.delayed(const Duration(milliseconds: 35));
            }
            if (!ok) break;
          }
          await _sendToPage({'connected': ok, 'busy': false, 'message': ok ? 'A4-style bill printer ko send ho gaya.' : 'Bill ka data printer tak poora nahi pohancha. Dobara try karein.'});
        } finally {
          printerBusy = false;
        }
      }
    } catch (e) { printerBusy = false; await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Printer error: $e'}); }
  }

  Future<void> _confirmExit() async {
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Exit FNS POS?'),
        content: const Text('Kya aap application band karna chahte hain?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Yes')),
        ],
      ),
    );
    if (shouldExit == true) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) { if (!didPop) _confirmExit(); },
    child: Scaffold(body: SafeArea(child: Stack(children: [
      WebViewWidget(controller: controller),
      if (loading) const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator(color: Color(0xFF087A4B))),
      if (error != null) Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off, size: 46),
          const SizedBox(height: 12),
          const Text("POS website load nahi ho saki."),
          const SizedBox(height: 8),
          Text(error!, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: () { setState(() { loading = true; error = null; }); controller.loadRequest(Uri.parse(posUrl)); }, child: const Text("Dobara Koshish Karein")),
        ]),
      )),
    ]))),
  );
}
