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
      await Future.delayed(const Duration(milliseconds: 500));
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
  if(r.busy!==true) window.__fnsThermalPrintPending=false;
  const status=document.getElementById('fnsPrinterStatus'); if(status)status.textContent=r.message||'';
  const test=document.getElementById('fnsTestPrinter'),disc=document.getElementById('fnsDisconnectPrinter');
  if(test)test.disabled=!r.connected;if(disc)disc.disabled=!r.connected;
  document.querySelectorAll('[data-fns-connect]').forEach(function(b){b.disabled=!!r.busy;});
  if(r.devices)window.fnsPrinterDevices(r.devices);
 };
 const oldPrintBill=window.printBill;
 window.printBill=function(format){
  if(format!=='thermal'){if(oldPrintBill)oldPrintBill(format);else window.print();return;}
  if(window.__fnsThermalPrintPending)return;
  window.__fnsThermalPrintPending=true;
  const root=document.querySelector('#invoiceContent .receipt');
  if(!root){window.__fnsThermalPrintPending=false;alert('Invoice receipt nahi mila.');return;}
  const capture=async()=>{
   if(!window.html2canvas){
    await new Promise((resolve,reject)=>{
     const sc=document.createElement('script');sc.src='https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js';
     sc.onload=resolve;sc.onerror=()=>reject(new Error('Receipt capture library load nahi hui'));document.head.appendChild(sc);
     setTimeout(()=>reject(new Error('Receipt capture timeout')),12000);
    });
   }
   const host=document.createElement('div');
   host.style.cssText='position:fixed;left:-12000px;top:0;width:700px;background:#fff;z-index:-1';
   const clone=root.cloneNode(true);
   clone.style.width='700px';clone.style.maxWidth='none';clone.style.boxSizing='border-box';clone.style.background='#fff';
   host.appendChild(clone);document.body.appendChild(host);
   try{
    await Promise.all(Array.from(clone.querySelectorAll('img')).map(im=>im.decode?im.decode().catch(()=>{}):Promise.resolve()));
    const canvas=await window.html2canvas(clone,{backgroundColor:'#ffffff',scale:2,useCORS:true,allowTaint:false,width:700,windowWidth:794,scrollX:0,scrollY:0});
    FnsPrinter.postMessage(JSON.stringify({action:'printReceipt',imageData:canvas.toDataURL('image/png').split(',')[1]}));
   }finally{host.remove();}
  };
  capture().catch(e=>{window.__fnsThermalPrintPending=false;FnsPrinter.postMessage(JSON.stringify({action:'captureError',message:e.message}));});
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
        final mac = savedPrinterMac;
        if (mac == null || mac.isEmpty) { await _sendToPage({'connected': false, 'message': 'Saved printer address nahi mila. Find Paired Printer se dobara connect karein.'}); return; }
        var reconnected = await PrintBluetoothThermal.connectionStatus;
        if (!reconnected) {
          reconnected = await PrintBluetoothThermal.connect(macPrinterAddress: mac).timeout(const Duration(seconds: 20), onTimeout: () => false);
        }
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
        if (printerBusy) {
          await _sendToPage({'connected': printerConnected, 'busy': true, 'message': 'Print pehle se process ho raha hai; duplicate request rok di gayi.'});
          return;
        }
        printerBusy = true;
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
                final loadedLogo = await NetworkAssetBundle(resolved).load('').timeout(const Duration(seconds: 4));
                logoBytes = loadedLogo.buffer.asUint8List();
              }
            } catch (_) {}
          }
          if (logoBytes.isEmpty) {
            try { logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List(); } catch (_) {}
          }
          String escPosSafe(String value) => value.replaceAll(RegExp('[\\u2010-\\u2015\\u2212]'), '-').replaceAll('\\u00A0', ' ').trim();
          final business = escPosSafe((data['business'] ?? "SHERAZ MEDICAL & GENERAL STORE").toString());
          final address = escPosSafe((data['address'] ?? '').toString());
          final phone = escPosSafe((data['phone'] ?? '').toString());
          final meta = (data['meta'] as List? ?? const []).map((v) => escPosSafe(v.toString())).where((v) => v.isNotEmpty).toList();
          final rows = (data['rows'] as List? ?? const []);
          if (rows.isEmpty) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Bill ke item details nahi milay. Invoice dobara khol kar print karein.'});
            return;
          }
          final totals = (data['totals'] as List? ?? const []).map((v) => escPosSafe(v.toString())).where((v) => v.isNotEmpty).toList();
          final footer = <String>['Please check good and expiry date, no responsibility after delivery. Thanks.'];
          final pdfDoc = pw.Document();
          final pageHeight = (150 + rows.length * 38 + meta.length * 5 + totals.length * 6).clamp(180, 1200).toDouble();
          pdfDoc.addPage(pw.Page(
            pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, pageHeight * PdfPageFormat.mm, marginAll: 3 * PdfPageFormat.mm),
            build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
              if (logoBytes.isNotEmpty) pw.Center(child: pw.Image(pw.MemoryImage(logoBytes), height: 52, fit: pw.BoxFit.contain)),
              pw.Center(child: pw.Text(business, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13))),
              if (address.isNotEmpty) pw.Center(child: pw.Text(address, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
              if (phone.isNotEmpty) pw.Center(child: pw.Text(phone, style: const pw.TextStyle(fontSize: 8))),
              pw.Divider(),
              for (final line in meta) pw.Text(line, style: const pw.TextStyle(fontSize: 8)),
              pw.Divider(),
              for (final raw in rows) ...[
                pw.Container(
                  margin: const pw.EdgeInsets.only(bottom: 4),
                  padding: const pw.EdgeInsets.all(4),
                  decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.7)),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                    pw.Text(escPosSafe((raw as List).isNotEmpty ? raw[0].toString() : 'Item'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9)),
                    pw.Text('QTY: ${raw.length > 1 ? raw[1] : '0'}    RETAIL: ${raw.length > 2 ? raw[2] : '0'}', style: const pw.TextStyle(fontSize: 7)),
                    pw.Text('RATE: ${raw.length > 3 ? raw[3] : '0'}    TAX: ${raw.length > 4 ? raw[4] : '0'}', style: const pw.TextStyle(fontSize: 7)),
                    pw.Text('DISC: ${raw.length > 5 ? raw[5] : '0%'}    AMOUNT: ${raw.length > 6 ? raw[6] : '0'}', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                  ]),
                ),
              ],
              pw.Divider(),
              for (final line in totals) pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text(line, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold))),
              pw.SizedBox(height: 8),
              pw.Center(child: pw.Text(footer.join(' '), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7))),
              pw.Center(child: pw.Text('WE BELIEVE IN TRUTH IN BUSINESS', textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold))),
            ]),
          ));
          final pdfBytes = await pdfDoc.save();
          final profile = await CapabilityProfile.load().timeout(const Duration(seconds: 8));
          final generator = Generator(PaperSize.mm80, profile);
          final bytes = <int>[]..addAll(generator.reset());
          await for (final rasterPage in Printing.raster(pdfBytes, dpi: 203)) {
            final png = await rasterPage.toPng();
            final decoded = img.decodePng(png);
            if (decoded != null) bytes.addAll(generator.image(decoded, align: PosAlign.center));
          }
          bytes.addAll(generator.feed(2));
          var ok = true;
          for (var offset = 0; offset < bytes.length; offset += 64) {
            final packetEnd = (offset + 64 < bytes.length) ? offset + 64 : bytes.length;
            final sent = await PrintBluetoothThermal.writeBytes(bytes.sublist(offset, packetEnd)).timeout(const Duration(seconds: 12), onTimeout: () => false);
            if (!sent) { ok = false; break; }
            await Future.delayed(const Duration(milliseconds: 80));
          }
          await _sendToPage({'connected': ok, 'busy': false, 'message': ok ? 'Direct thermal bill printer ko send ho gaya.' : 'Bill ka data printer tak poora nahi pohancha. Dobara try karein.'});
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
