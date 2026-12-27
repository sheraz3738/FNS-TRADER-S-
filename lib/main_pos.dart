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
  const items=Array.from(root.querySelectorAll('.receipt-item')).map(table=>{
   const rows=Array.from(table.querySelectorAll('tr'));
   const name=table.querySelector('.item-name')?.innerText?.trim()||'Item';
   const cells=rows.length>2?Array.from(rows[2].querySelectorAll('td')).map(td=>td.innerText.trim()):[];
   return {name:name,values:cells};
  });
  const meta=Array.from(root.querySelectorAll('.receipt-meta > div')).map(el=>el.innerText.trim()).filter(Boolean);
  const totals=Array.from(root.querySelectorAll('.receipt-total > div,.receipt-total > b')).map(el=>el.innerText.trim()).filter(Boolean);
  const storeName=root.querySelector('.receipt-head h2')?.innerText?.trim()||'FNS TRADERS';
  const footer=root.querySelector('.receipt-foot')?.innerText?.trim()||'Please check good and expiry date, no responsibility after delivery. Thanks.';
  const logoUrl=root.querySelector('.receipt-head img')?.src||'';
  FnsPrinter.postMessage(JSON.stringify({action:'printReceiptData',storeName:storeName,logoUrl:logoUrl,meta:meta,items:items,totals:totals,footer:footer}));
 };
})();
""";
    try { await controller.runJavaScript(script); } catch (_) {}
  }

  Future<void> _printReceiptData(Map<String, dynamic> data) async {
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
      final storeName = (data['storeName'] ?? "SHERAZ MEDICAL & GENERAL STORE").toString();
      final meta = (data['meta'] as List? ?? []).map((e) => e.toString()).toList();
      final items = (data['items'] as List? ?? []).map((e) => Map<String,dynamic>.from(e as Map)).toList();
      final totals = (data['totals'] as List? ?? []).map((e) => e.toString()).toList();
      final footer = (data['footer'] ?? 'Please check good and expiry date, no responsibility after delivery. Thanks.').toString();
      final logoUrl = (data['logoUrl'] ?? '').toString();
      Uint8List logoBytes;
      try {
        if (logoUrl.startsWith('http://') || logoUrl.startsWith('https://')) {
          logoBytes = (await NetworkAssetBundle(Uri.parse(logoUrl)).load(logoUrl)).buffer.asUint8List();
        } else {
          logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List();
        }
      } catch (_) {
        logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List();
      }
      var lineCount = totals.length + ((footer.length / 36).ceil());
      for (final line in meta) { lineCount += (line.length / 34).ceil().clamp(1, 3).toInt(); }
      for (final item in items) { lineCount += 3 + ((item['name'] ?? '').toString().length / 32).ceil(); }
      final pageHeight = (55 + lineCount * 4.5 + items.length * 4.0).clamp(120, 3000).toDouble();
      final pdf = pw.Document();
      pdf.addPage(pw.Page(
        pageFormat: PdfPageFormat(76 * PdfPageFormat.mm, pageHeight * PdfPageFormat.mm, marginAll: 2 * PdfPageFormat.mm),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Center(child: pw.Image(pw.MemoryImage(logoBytes), width: 27 * PdfPageFormat.mm, height: 17 * PdfPageFormat.mm, fit: pw.BoxFit.contain)),
          pw.Center(child: pw.Text(storeName, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold))),
          pw.Divider(),
          for (final line in meta) pw.Text(line, style: const pw.TextStyle(fontSize: 6)),
          pw.Divider(),
          for (final item in items) pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 2),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
              pw.Padding(padding: const pw.EdgeInsets.fromLTRB(2, 2, 2, 1),
                child: pw.Text((item['name'] ?? 'Item').toString(), style: pw.TextStyle(fontSize: 6.5, fontWeight: pw.FontWeight.bold))),
              pw.TableHelper.fromTextArray(
                headers: ['QTY','RETAIL','RATE','TAX','DISC.%','AMOUNT'],
                data: [((item['values'] as List?) ?? []).map((v) => v.toString()).toList()],
                border: pw.TableBorder.all(width: 0.4),
                headerStyle: pw.TextStyle(fontSize: 4.4, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 4.8),
                columnWidths: {
                  0: const pw.FlexColumnWidth(8),
                  1: const pw.FlexColumnWidth(16),
                  2: const pw.FlexColumnWidth(14),
                  3: const pw.FlexColumnWidth(10),
                  4: const pw.FlexColumnWidth(14),
                  5: const pw.FlexColumnWidth(22),
                },
                cellAlignment: pw.Alignment.center,
                cellPadding: const pw.EdgeInsets.all(1),
              ),
            ]),
          ),
          pw.Divider(),
          for (final line in totals) pw.Text(line, style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 4),
          pw.Center(child: pw.Text(footer, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 5.5, fontWeight: pw.FontWeight.bold))),
        ]),
      ));
      final pdfBytes = await pdf.save();
      final profile = await CapabilityProfile.load().timeout(const Duration(seconds: 10));
      final generator = Generator(PaperSize.mm80, profile);
      final bytes = <int>[]..addAll(generator.reset());
      await for (final page in Printing.raster(pdfBytes, dpi: 203)) {
        final decoded = img.decodePng(await page.toPng());
        if (decoded == null) continue;
        var minX = decoded.width, minY = decoded.height, maxX = -1, maxY = -1;
        for (var y = 0; y < decoded.height; y += 2) {
          for (var x = 0; x < decoded.width; x += 2) {
            final p = decoded.getPixel(x, y);
            if (p.r < 238 || p.g < 238 || p.b < 238) {
              if (x < minX) minX = x; if (x > maxX) maxX = x;
              if (y < minY) minY = y; if (y > maxY) maxY = y;
            }
          }
        }
        if (maxX < minX || maxY < minY) continue;
        minX = (minX - 8).clamp(0, decoded.width - 1).toInt();
        minY = (minY - 8).clamp(0, decoded.height - 1).toInt();
        maxX = (maxX + 8).clamp(0, decoded.width - 1).toInt();
        maxY = (maxY + 8).clamp(0, decoded.height - 1).toInt();
        final crop = img.copyCrop(decoded, x: minX, y: minY, width: maxX-minX+1, height: maxY-minY+1);
        for (var y=0;y<crop.height;y++) { for (var x=0;x<crop.width;x++) {
          final p=crop.getPixel(x,y); final lum=(p.r*299+p.g*587+p.b*114)~/1000;
          final v=lum<220?0:255; crop.setPixelRgb(x,y,v,v,v);
        }}
        final thermal = img.copyResize(crop,width:576,interpolation:img.Interpolation.average);
        bytes.addAll(List<int>.from(generator.image(thermal,align:PosAlign.center)));
      }
      bytes.addAll(generator.feed(1));
      var sentOk=true;
      for(var offset=0;offset<bytes.length;offset+=1024){
        final packetEnd=(offset+1024<bytes.length)?offset+1024:bytes.length;
        final ok=await PrintBluetoothThermal.writeBytes(List<int>.from(bytes.sublist(offset,packetEnd))).timeout(const Duration(seconds:15),onTimeout:()=>false);
        if(!ok){sentOk=false;break;}
        await Future.delayed(const Duration(milliseconds:25));
      }
      await _sendToPage({'connected':sentOk,'busy':false,'message':sentOk?'Final thermal bill printer ko send ho gaya.':'Bill ka data printer tak poora send nahi hua.'});
    } finally {
      printerBusy = false;
    }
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
        for (var offset = 0; offset < testBytes.length; offset += 512) {
          final end = (offset + 512 < testBytes.length) ? offset + 512 : testBytes.length;
          final sent = await PrintBluetoothThermal.writeBytes(testBytes.sublist(offset, end)).timeout(const Duration(seconds: 10), onTimeout: () => false);
          if (!sent) { ok = false; break; }
          await Future.delayed(const Duration(milliseconds: 10));
        }
        await _sendToPage({'connected': printerConnected, 'message': ok ? 'Test data printer ko bhej diya gaya.' : 'Printer ko data send nahi hua. Bluetooth session dobara check karein.'});
      } else if (action == 'captureError') {
        await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'A4 receipt capture nahi hui: ' + (data['message'] ?? 'Unknown error').toString()});
      } else if (action == 'printReceiptData') {
        await _printReceiptData(data);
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
          final imageData = (data['imageData'] ?? '').toString();
          if (imageData.isEmpty) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'A4 receipt image data nahi mila.'});
            return;
          }
          final receiptImageBytes = base64Decode(imageData);
          final receiptImage = img.decodeImage(receiptImageBytes);
          if (receiptImage == null) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'A4 receipt image decode nahi hui.'});
            return;
          }
          // Wrap the captured A4-width receipt in a PDF, then rasterize that same content for ESC/POS.
          final pdfDoc = pw.Document();
          final thermalWidth = 76 * PdfPageFormat.mm;
          final contentWidth = 70 * PdfPageFormat.mm;
          final imageHeight = contentWidth * receiptImage.height / receiptImage.width;
          final requiredPageHeight = imageHeight + (24 * PdfPageFormat.mm);
          final pageHeight = requiredPageHeight;
          pdfDoc.addPage(pw.Page(
            pageFormat: PdfPageFormat(thermalWidth, pageHeight, marginAll: 0),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Padding(
              padding: pw.EdgeInsets.only(top: 12 * PdfPageFormat.mm),
              child: pw.Align(
                alignment: pw.Alignment.topCenter,
                child: pw.Image(pw.MemoryImage(receiptImageBytes), width: contentWidth, height: imageHeight, fit: pw.BoxFit.fill),
              ),
            ),
          ));
          final pdfBytes = await pdfDoc.save();
          final profile = await CapabilityProfile.load().timeout(const Duration(seconds: 8));
          final generator = Generator(PaperSize.mm80, profile);
          final bytes = <int>[]..addAll(generator.reset());
          await for (final rasterPage in Printing.raster(pdfBytes, dpi: 203)) {
            final png = await rasterPage.toPng();
            final decoded = img.decodePng(png);
            if (decoded != null) {
              // Crop to the actual printed content, not the full A4 sheet.
              var minX = decoded.width;
              var minY = decoded.height;
              var maxX = -1;
              var maxY = -1;
              for (var y = 0; y < decoded.height; y += 2) {
                for (var x = 0; x < decoded.width; x += 2) {
                  final pixel = decoded.getPixel(x, y);
                  if (pixel.r < 235 || pixel.g < 235 || pixel.b < 235) {
                    if (x < minX) minX = x;
                    if (x > maxX) maxX = x;
                    if (y < minY) minY = y;
                    if (y > maxY) maxY = y;
                  }
                }
              }
              if (maxX >= minX && maxY >= minY) {
                const edge = 10;
                minX = (minX - edge).clamp(0, decoded.width - 1).toInt();
                minY = (minY - edge).clamp(0, decoded.height - 1).toInt();
                maxX = (maxX + edge).clamp(0, decoded.width - 1).toInt();
                maxY = (maxY + edge).clamp(0, decoded.height - 1).toInt();
                final cropped = img.copyCrop(decoded, x: minX, y: minY,
                  width: maxX - minX + 1, height: maxY - minY + 1);
                // Darken anti-aliased PDF text for thermal paper.
                for (var y = 0; y < cropped.height; y++) {
                  for (var x = 0; x < cropped.width; x++) {
                    final pixel = cropped.getPixel(x, y);
                    final luminance = (pixel.r * 299 + pixel.g * 587 + pixel.b * 114) ~/ 1000;
                    final value = luminance < 220 ? 0 : 255;
                    cropped.setPixelRgb(x, y, value, value, value);
                  }
                }
                final thermalImage = img.copyResize(cropped, width: 576,
                  interpolation: img.Interpolation.average);
                bytes.addAll(List<int>.from(generator.image(thermalImage, align: PosAlign.center)));
              }
            }
          }
          bytes.addAll(generator.feed(2));
          var ok = true;
          for (var offset = 0; offset < bytes.length; offset += 1024) {
            final packetEnd = (offset + 1024 < bytes.length) ? offset + 1024 : bytes.length;
            final sent = await PrintBluetoothThermal.writeBytes(List<int>.from(bytes.sublist(offset, packetEnd))).timeout(const Duration(seconds: 15), onTimeout: () => false);
            if (!sent) { ok = false; break; }
            await Future.delayed(const Duration(milliseconds: 25));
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
