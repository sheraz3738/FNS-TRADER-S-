import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;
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
   const rows=Array.from(root.querySelectorAll('.receipt-table tbody tr')).map(tr=>Array.from(tr.querySelectorAll('td')).map(td=>(td.innerText||td.textContent||'').trim()));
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
        final connected = await _ensurePrinterConnected();
        if (!connected) { await _sendToPage({'connected': false, 'message': 'Printer connected nahi hai. Dobara connect karein.'}); return; }
        final ok = await PrintBluetoothThermal.writeString(printText: PrintTextSize(size: 2, text: "FNS TRADER'S\nPOS PRINTER TEST\n80mm Thermal Printer\n\n\n"));
        await _sendToPage({'connected': ok, 'message': ok ? 'Test receipt bhej di gayi hai.' : 'Test print nahi ho saka.'});
      } else if (action == 'printReceipt') {
        printerBusy = true;
        if (!await _ensurePrinterConnected()) { printerBusy = false; await _sendToPage({'connected': false, 'busy': false, 'message': 'Printer connected nahi hai. Settings mein connect karein.'}); return; }
        final profile = await CapabilityProfile.load();
        final generator = Generator(PaperSize.mm80, profile);
        final bytes = <int>[]..addAll(generator.reset());
        var logoPrinted = false;
        final logoUri = (data['logo'] ?? '').toString();
        if (logoUri.isNotEmpty) {
          try {
            Uint8List raw;
            if (logoUri.startsWith('data:image/')) {
              final comma = logoUri.indexOf(',');
              if (comma < 0) throw const FormatException('Invalid logo data URI');
              raw = base64Decode(logoUri.substring(comma + 1));
            } else {
              final logoUriResolved = logoUri.startsWith('http')
                  ? Uri.parse(logoUri)
                  : Uri.parse(posUrl).resolve(logoUri);
              raw = (await NetworkAssetBundle(logoUriResolved).load('')).buffer.asUint8List();
            }
            final decoded = img.decodeImage(raw);
            if (decoded != null) {
              bytes.addAll(generator.imageRaster(img.copyResize(decoded, width: 320), align: PosAlign.center));
              bytes.addAll(generator.feed(1));
              logoPrinted = true;
            }
          } catch (_) {}
        }
        if (!logoPrinted) {
          try {
            final fallback = img.decodeImage((await rootBundle.load('fns_logo.webp')).buffer.asUint8List());
            if (fallback != null) {
              bytes.addAll(generator.imageRaster(img.copyResize(fallback, width: 320), align: PosAlign.center));
              bytes.addAll(generator.feed(1));
            }
          } catch (_) {}
        }
        bytes.addAll(generator.text((data['business'] ?? "FNS TRADERS").toString(), styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2)));
        final shopAddress = (data['address'] ?? '').toString().trim();
        if (shopAddress.isNotEmpty) bytes.addAll(generator.text('($shopAddress)', styles: const PosStyles(align: PosAlign.center, fontType: PosFontType.fontB)));
        final shopPhone = (data['phone'] ?? '').toString().trim();
        if (shopPhone.isNotEmpty) bytes.addAll(generator.text('($shopPhone)', styles: const PosStyles(align: PosAlign.center, fontType: PosFontType.fontB)));
        bytes.addAll(generator.hr());
        final meta = (data['meta'] as List? ?? const []).map((v) => v.toString().trim()).where((v) => v.isNotEmpty).toList();
        String metaValue(String label) => meta.map((v) => v.replaceAll(RegExp(r'^[()]|[()]
        final bill = metaValue('Bill Number:').replaceFirst(RegExp(r'^Bill Number:\s*', caseSensitive: false), '');
        final date = metaValue('Date:').replaceFirst(RegExp(r'^Date:\s*', caseSensitive: false), '');
        final customer = metaValue('Customer Name:').replaceFirst(RegExp(r'^Customer Name:\s*', caseSensitive: false), '');
        if (bill.isNotEmpty) bytes.addAll(generator.text('Bill: ' + bill, styles: const PosStyles(bold: true)));
        if (date.isNotEmpty) bytes.addAll(generator.text('Date: ' + date));
        if (customer.isNotEmpty) bytes.addAll(generator.text('Customer: ' + customer));
        bytes.addAll(generator.hr());
        bytes.addAll(generator.row([
          PosColumn(text: 'ITEM', width: 5, styles: const PosStyles(bold: true)),
          PosColumn(text: 'QTY', width: 1, styles: const PosStyles(align: PosAlign.center, bold: true)),
          PosColumn(text: 'RATE', width: 2, styles: const PosStyles(align: PosAlign.right, bold: true)),
          PosColumn(text: 'DISC.', width: 2, styles: const PosStyles(align: PosAlign.right, bold: true)),
          PosColumn(text: 'TOTAL', width: 2, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
        bytes.addAll(generator.hr());
        final rows = (data['rows'] as List? ?? const []);
        var subtotal = 0.0;
        var totalDiscount = 0.0;
        var grandTotal = 0.0;
        for (final rawRow in rows) {
          final row = (rawRow as List).map((v) => v.toString()).toList();
          String clean(String value) => value.trim().startsWith('(') && value.trim().endsWith(')')
              ? value.trim().substring(1, value.trim().length - 1) : value.trim();
          final name = clean(row.length > 1 ? row[1] : 'Item');
          final qty = double.tryParse(clean(row.length > 2 ? row[2] : '0').replaceAll(',', '')) ?? 0;
          final discount = double.tryParse(clean(row.length > 3 ? row[3] : '0').replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;
          final rate = double.tryParse(clean(row.length > 4 ? row[4] : '0').replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;
          final amount = double.tryParse(clean(row.length > 6 ? row[6] : '0').replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? ((rate * qty) - discount);
          subtotal += rate * qty;
          totalDiscount += discount;
          grandTotal += amount;
          bytes.addAll(generator.row([
            PosColumn(text: name, width: 5, styles: const PosStyles(fontType: PosFontType.fontB)),
            PosColumn(text: qty == qty.roundToDouble() ? qty.toInt().toString() : qty.toString(), width: 1, styles: const PosStyles(align: PosAlign.center, fontType: PosFontType.fontB)),
            PosColumn(text: rate.toStringAsFixed(0), width: 2, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
            PosColumn(text: discount.toStringAsFixed(0), width: 2, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
            PosColumn(text: amount.toStringAsFixed(0), width: 2, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
          ]));
          bytes.addAll(generator.hr());
        }
        String rs(double value) => 'Rs ' + value.toStringAsFixed(0).replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
        bytes.addAll(generator.row([
          PosColumn(text: 'Subtotal', width: 6),
          PosColumn(text: rs(subtotal), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
        bytes.addAll(generator.row([
          PosColumn(text: 'Discount', width: 6),
          PosColumn(text: rs(totalDiscount), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
        bytes.addAll(generator.hr());
        bytes.addAll(generator.row([
          PosColumn(text: 'TOTAL', width: 6, styles: const PosStyles(bold: true, height: PosTextSize.size2)),
          PosColumn(text: rs(grandTotal), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true, height: PosTextSize.size2)),
        ]));
        bytes.addAll(generator.feed(1));
        bytes.addAll(generator.text('Thank you for shopping with us!', styles: const PosStyles(align: PosAlign.center, bold: true, fontType: PosFontType.fontB)));
        bytes.addAll(generator.feed(3));
        // Long receipts with raster logos can exceed small printer buffers.
        var ok = true;
        for (var offset = 0; offset < bytes.length; offset += 512) {
          final packetEnd = (offset + 512 < bytes.length) ? offset + 512 : bytes.length;
          final sent = await PrintBluetoothThermal.writeBytes(bytes.sublist(offset, packetEnd));
          if (!sent) { ok = false; break; }
          await Future.delayed(const Duration(milliseconds: 35));
        }
        printerBusy = false;
        await _sendToPage({'connected': ok, 'busy': false, 'message': ok ? 'Bill printer ko bhej diya gaya.' : 'Bill ka data printer tak poora nahi pohancha. Dobara try karein.'});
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
), '').trim()).firstWhere((v) => v.toLowerCase().startsWith(label.toLowerCase()), orElse: () => '');
        final bill = metaValue('Bill Number:').replaceFirst(RegExp(r'^Bill Number:\s*', caseSensitive: false), '');
        final date = metaValue('Date:').replaceFirst(RegExp(r'^Date:\s*', caseSensitive: false), '');
        final customer = metaValue('Customer Name:').replaceFirst(RegExp(r'^Customer Name:\s*', caseSensitive: false), '');
        if (bill.isNotEmpty) bytes.addAll(generator.text('Bill: ' + bill, styles: const PosStyles(bold: true)));
        if (date.isNotEmpty) bytes.addAll(generator.text('Date: ' + date));
        if (customer.isNotEmpty) bytes.addAll(generator.text('Customer: ' + customer));
        bytes.addAll(generator.hr());
        bytes.addAll(generator.row([
          PosColumn(text: 'ITEM', width: 6, styles: const PosStyles(bold: true)),
          PosColumn(text: 'QTY', width: 2, styles: const PosStyles(align: PosAlign.center, bold: true)),
          PosColumn(text: 'RATE', width: 2, styles: const PosStyles(align: PosAlign.right, bold: true)),
          PosColumn(text: 'TOTAL', width: 2, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
        bytes.addAll(generator.hr());
        final rows = (data['rows'] as List? ?? const []);
        var subtotal = 0.0;
        var totalDiscount = 0.0;
        var grandTotal = 0.0;
        for (final rawRow in rows) {
          final row = (rawRow as List).map((v) => v.toString()).toList();
          String clean(String value) => value.trim().startsWith('(') && value.trim().endsWith(')')
              ? value.trim().substring(1, value.trim().length - 1) : value.trim();
          final name = clean(row.length > 1 ? row[1] : 'Item');
          final qty = double.tryParse(clean(row.length > 2 ? row[2] : '0').replaceAll(',', '')) ?? 0;
          final discount = double.tryParse(clean(row.length > 3 ? row[3] : '0').replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;
          final rate = double.tryParse(clean(row.length > 4 ? row[4] : '0').replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;
          final amount = double.tryParse(clean(row.length > 6 ? row[6] : '0').replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? ((rate * qty) - discount);
          subtotal += rate * qty;
          totalDiscount += discount;
          grandTotal += amount;
          bytes.addAll(generator.row([
            PosColumn(text: name, width: 6, styles: const PosStyles(fontType: PosFontType.fontB)),
            PosColumn(text: qty == qty.roundToDouble() ? qty.toInt().toString() : qty.toString(), width: 2, styles: const PosStyles(align: PosAlign.center, fontType: PosFontType.fontB)),
            PosColumn(text: 'Rs ' + rate.toStringAsFixed(0), width: 2, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
            PosColumn(text: 'Rs ' + amount.toStringAsFixed(0), width: 2, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
          ]));
          bytes.addAll(generator.hr());
        }
        String rs(double value) => 'Rs ' + value.toStringAsFixed(0).replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
        bytes.addAll(generator.row([
          PosColumn(text: 'Subtotal', width: 6),
          PosColumn(text: rs(subtotal), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
        bytes.addAll(generator.row([
          PosColumn(text: 'Discount', width: 6),
          PosColumn(text: rs(totalDiscount), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true)),
        ]));
        bytes.addAll(generator.hr());
        bytes.addAll(generator.row([
          PosColumn(text: 'TOTAL', width: 6, styles: const PosStyles(bold: true, height: PosTextSize.size2)),
          PosColumn(text: rs(grandTotal), width: 6, styles: const PosStyles(align: PosAlign.right, bold: true, height: PosTextSize.size2)),
        ]));
        bytes.addAll(generator.feed(1));
        bytes.addAll(generator.text('Thank you for shopping with us!', styles: const PosStyles(align: PosAlign.center, bold: true, fontType: PosFontType.fontB)));
        bytes.addAll(generator.feed(3));
        // Long receipts with raster logos can exceed small printer buffers.
        var ok = true;
        for (var offset = 0; offset < bytes.length; offset += 512) {
          final packetEnd = (offset + 512 < bytes.length) ? offset + 512 : bytes.length;
          final sent = await PrintBluetoothThermal.writeBytes(bytes.sublist(offset, packetEnd));
          if (!sent) { ok = false; break; }
          await Future.delayed(const Duration(milliseconds: 35));
        }
        printerBusy = false;
        await _sendToPage({'connected': ok, 'busy': false, 'message': ok ? 'Bill printer ko bhej diya gaya.' : 'Bill ka data printer tak poora nahi pohancha. Dobara try karein.'});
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
