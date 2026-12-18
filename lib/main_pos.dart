import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:permission_handler/permission_handler.dart';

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

class _PosWebsiteScreenState extends State<PosWebsiteScreen> {
  late final WebViewController controller;
  bool loading = true;
  bool printerConnected = false;
  String? error;
  static const posUrl = "https://sheraz3738.github.io/FNS-TRADER-S-/pos/";

  @override
  void initState() {
    super.initState();
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFF4F8F5))
      ..addJavaScriptChannel('FnsPrinter', onMessageReceived: _handlePrinterMessage)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) { if (mounted) setState(() { loading = true; error = null; }); },
        onPageFinished: (_) { if (mounted) setState(() => loading = false); _installPrinterPanel(); },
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
  if(format==='thermal'){const invoice=document.getElementById('invoiceContent');FnsPrinter.postMessage(JSON.stringify({action:'printReceipt',text:invoice?invoice.innerText:''}));}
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
        await _sendToPage({'connected': printerConnected, 'message': 'Paired devices: \${devices.length}', 'devices': devices});
      } else if (action == 'connect') {
        final scanPermission = await Permission.bluetoothScan.request();
        final permission = await Permission.bluetoothConnect.request();
        if (!scanPermission.isGranted || !permission.isGranted) { await _sendToPage({'connected': false, 'message': 'Bluetooth permission allow nahi hui.'}); return; }
        await _sendToPage({'connected': false, 'busy': true, 'message': 'Connecting to ${data['name'] ?? 'printer'}...'});
        final ok = await PrintBluetoothThermal.connect(macPrinterAddress: data['mac'].toString()).timeout(const Duration(seconds: 15), onTimeout: () => false);
        printerConnected = ok;
        await _sendToPage({'connected': ok, 'message': ok ? 'Printer connect ho gaya.' : 'Printer connect nahi hua. Printer ON aur paired hona chahiye.'});
      } else if (action == 'disconnect') {
        await PrintBluetoothThermal.disconnect; printerConnected = false;
        await _sendToPage({'connected': false, 'message': 'Printer disconnect ho gaya.'});
      } else if (action == 'test') {
        final connected = await PrintBluetoothThermal.connectionStatus;
        if (!connected) { printerConnected = false; await _sendToPage({'connected': false, 'message': 'Printer connected nahi hai. Dobara connect karein.'}); return; }
        final ok = await PrintBluetoothThermal.writeString(printText: PrintTextSize(size: 2, text: "FNS TRADER'S\nPOS PRINTER TEST\n80mm Thermal Printer\n\n\n"));
        await _sendToPage({'connected': ok, 'message': ok ? 'Test receipt bhej di gayi hai.' : 'Test print nahi ho saka.'});
      } else if (action == 'printReceipt') {
        final connected = await PrintBluetoothThermal.connectionStatus;
        if (!connected) { printerConnected = false; await _sendToPage({'connected': false, 'message': 'Printer connected nahi hai. Settings mein connect karein.'}); return; }
        final raw = (data['text'] ?? '').toString();
        final lines = raw.split('\n').map((s) => s.trimRight()).where((s) => s.isNotEmpty).toList();
        final receipt = lines.map((line) => line.length > 42 ? line.substring(0, 42) : line).join('\n');
        final ok = await PrintBluetoothThermal.writeString(printText: PrintTextSize(size: 1, text: "$receipt\n\n\n"));
        await _sendToPage({'connected': ok, 'message': ok ? 'Receipt printer ko bhej di gayi.' : 'Receipt print nahi ho saki.'});
      }
    } catch (e) { await _sendToPage({'connected': printerConnected, 'message': 'Printer error: $e'}); }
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
