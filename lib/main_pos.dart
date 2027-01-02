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
  Timer? _printerBusyWatchdog;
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
        onPageFinished: (_) async { if (mounted) setState(() => loading = false); for (var attempt = 0; attempt < 6; attempt++) { await _installPrinterPanel(); final installed = await controller.runJavaScriptReturningResult("document.getElementById('nativePrinterPanel') !== null"); if (installed.toString() == 'true') break; await Future.delayed(const Duration(milliseconds: 500)); } await _restorePrinterConnection(); },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) setState(() { loading = false; error = e.description; });
        },
      ))
      ..loadRequest(Uri.parse(posUrl));
  }


  void _setPrinterBusy(bool value) {
    _printerBusyWatchdog?.cancel();
    printerBusy = value;
    if (value) {
      // Prevent an unreturned print-dialog/Bluetooth callback from locking POS forever.
      _printerBusyWatchdog = Timer(const Duration(minutes: 2), () {
        _setPrinterBusy(false);
        if (mounted) {
          _sendToPage({
            'connected': printerConnected,
            'busy': false,
            'message': 'Pichli print request ka response nahi mila. Ab dobara print try kar sakte hain.',
          });
        }
      });
    }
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
    _printerBusyWatchdog?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _restorePrinterConnection() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mac = prefs.getString('fns_pos_printer_mac');
      savedPrinterMac = mac; savedPrinterName = prefs.getString('fns_pos_printer_name');
      if (mac == null || mac.isEmpty) return;
      // Android 12+ requires BLUETOOTH_CONNECT before querying Bluetooth state.
      final connectPermission = await Permission.bluetoothConnect.request();
      if (!connectPermission.isGranted) {
        printerConnected = false;
        if (mounted) await _sendToPage({'connected': false, 'message': 'Nearby devices permission allow karein, phir printer reconnect karein.'});
        return;
      }
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        printerConnected = false;
        if (mounted) await _sendToPage({'connected': false, 'message': 'Mobile Bluetooth ON karein, phir printer reconnect karein.'});
        return;
      }
      var connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) connected = await PrintBluetoothThermal.connect(macPrinterAddress: mac).timeout(const Duration(seconds: 20), onTimeout: () => false);
      printerConnected = connected;
      if (connected) _startPrinterKeepAlive();
      if (mounted) await _sendToPage({'connected': connected, 'message': connected ? 'Saved printer dobara connect ho gaya.' : 'Saved printer reconnect nahi hua. Find Paired Printer se try karein.'});
    } catch (_) { printerConnected = false; }
  }

  Future<bool> _ensurePrinterConnected() async {
    // Android 12+ can throw SecurityException when Bluetooth state is queried
    // before the Nearby Devices (BLUETOOTH_CONNECT) runtime permission is granted.
    final connectPermission = await Permission.bluetoothConnect.request();
    if (!connectPermission.isGranted) {
      printerConnected = false;
      return false;
    }
    if (!await PrintBluetoothThermal.bluetoothEnabled) {
      printerConnected = false;
      return false;
    }

    var connected = await PrintBluetoothThermal.connectionStatus;
    if (connected) {
      printerConnected = true;
      return true;
    }

    final prefs = await SharedPreferences.getInstance();
    String? mac = savedPrinterMac ?? prefs.getString('fns_pos_printer_mac');
    String? name = savedPrinterName ?? prefs.getString('fns_pos_printer_name');

    final paired = await PrintBluetoothThermal.pairedBluetooths.timeout(
      const Duration(seconds: 12),
      onTimeout: () => <BluetoothInfo>[],
    );

    // A previously saved MAC can become stale after the printer is re-paired.
    // Match it against the current paired-device list; otherwise select the
    // named printer or the only paired device rather than retrying a dead MAC.
    BluetoothInfo? selected;
    if (mac != null && mac.isNotEmpty) {
      for (final device in paired) {
        if (device.macAdress.trim().toUpperCase() == mac.trim().toUpperCase()) {
          selected = device;
          break;
        }
      }
    }
    if (selected == null) {
      for (final device in paired) {
        if (device.name.trim().toLowerCase() == 'bluetooth printer') {
          selected = device;
          break;
        }
      }
    }
    if (selected == null && paired.length == 1) selected = paired.first;
    if (selected != null) {
      mac = selected.macAdress;
      name = selected.name;
    }
    if (mac == null || mac.isEmpty) {
      printerConnected = false;
      return false;
    }

    connected = await PrintBluetoothThermal.connect(macPrinterAddress: mac).timeout(
      const Duration(seconds: 20),
      onTimeout: () => false,
    );
    if (connected) {
      await Future.delayed(const Duration(milliseconds: 500));
      savedPrinterMac = mac;
      savedPrinterName = name ?? 'Bluetooth Printer';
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
 const section=document.getElementById('settings');
 if(!section) return false;
 let panel=document.getElementById('nativePrinterPanel');
 if(!panel){
   panel=document.createElement('div');
   panel.id='nativePrinterPanel';
   panel.style.cssText='background:#fff;border:1px solid #dce8e1;border-radius:15px;padding:18px;margin:16px 0;display:block;position:relative;z-index:20';
   section.appendChild(panel);
 }
 panel.innerHTML='<h3 style="margin:0 0 10px;color:#17251f">POS Bluetooth Printer Connection</h3><p id="fnsPrinterStatus" style="color:#6d7c74;margin:0 0 12px">Printer abhi connect nahi hai. Pehle Android Bluetooth settings mein printer pair karein.</p><div style="display:flex;gap:8px;flex-wrap:wrap"><button type="button" class="soft" id="fnsScanPrinter">Find Paired Printer</button><button type="button" class="primary" id="fnsTestPrinter" disabled>Test Print</button><button type="button" class="ghost" id="fnsDisconnectPrinter" disabled>Disconnect</button></div><div id="fnsPrinterList" style="margin-top:12px"></div><small style="display:block;color:#6d7c74;margin-top:10px">Printer ko Android Settings → Bluetooth mein pair karke yahan Find Paired Printer dabayein.</small>';
 if(!window.html2canvas&&!document.getElementById('fnsHtml2Canvas')){const captureScript=document.createElement('script');captureScript.id='fnsHtml2Canvas';captureScript.src='https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js';captureScript.async=true;captureScript.onerror=function(){if(window.html2canvas||document.getElementById('fnsHtml2CanvasFallback'))return;const fallback=document.createElement('script');fallback.id='fnsHtml2CanvasFallback';fallback.src='https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js';fallback.async=true;document.head.appendChild(fallback);};document.head.appendChild(captureScript);}
 document.getElementById('fnsScanPrinter').onclick=()=>{document.getElementById('fnsPrinterStatus').textContent='Paired Bluetooth printers search ho rahe hain...';FnsPrinter.postMessage(JSON.stringify({action:'list'}));};
 document.getElementById('fnsTestPrinter').onclick=()=>FnsPrinter.postMessage(JSON.stringify({action:'test'}));
 document.getElementById('fnsDisconnectPrinter').onclick=()=>FnsPrinter.postMessage(JSON.stringify({action:'disconnect'}));
 window.fnsPrinterDevices=function(devices){
  const box=document.getElementById('fnsPrinterList'); if(!box)return; box.innerHTML='';
  if(!devices.length){box.textContent='Koi paired Bluetooth device nahi mila. Android Settings mein printer pair karein.';return;}
  devices.forEach(function(d){const b=document.createElement('button');b.type='button';b.className='soft';b.style.cssText='display:block;width:100%;text-align:left;margin:6px 0';b.textContent=d.name+' ('+d.mac+') — Connect';b.setAttribute('data-fns-connect','1');b.onclick=function(){document.getElementById('fnsPrinterStatus').textContent='Connecting to '+d.name+'...';b.disabled=true;FnsPrinter.postMessage(JSON.stringify({action:'connect',mac:d.mac,name:d.name}));};box.appendChild(b);});
 };
 window.fnsPrinterResult=function(r){
  window.__fnsThermalPrintPending=false;
  const status=document.getElementById('fnsPrinterStatus'); if(status)status.textContent=r.message||'';
  const test=document.getElementById('fnsTestPrinter'),disc=document.getElementById('fnsDisconnectPrinter');
  if(test)test.disabled=!r.connected;if(disc)disc.disabled=!r.connected;
  document.querySelectorAll('[data-fns-connect]').forEach(function(b){b.disabled=!!r.busy;});
  if(r.devices)window.fnsPrinterDevices(r.devices);
 };
 // Send compact receipt text to native ESC/POS; no html2canvas bitmap capture.
 window.fnsNativePrintBill = async function(format, thermalAction) {
   if (format !== 'thermal') {
     const source = document.querySelector('#invoiceContent .receipt') || document.getElementById('invoiceContent');
     if (!source) { alert('Invoice content nahi mila.'); return; }
     let clone=null, style=null;
     try {
       let tries=0;
       while(!window.html2canvas && tries++<40) await new Promise(r=>setTimeout(r,150));
       if(!window.html2canvas) throw new Error('A4 capture library load nahi hui.');
       clone=source.cloneNode(true);
       clone.id='fnsA4PrintCapture';
       clone.style.cssText='position:absolute;left:0;top:0;width:190mm;min-width:190mm;max-width:190mm;box-sizing:border-box;flex:none;align-self:flex-start;margin:0;padding:0;background:#fff;color:#000;display:block;overflow:visible;z-index:99999;transform:none';
       style=document.createElement('style');
       style.textContent='#fnsA4PrintCapture{display:block!important;position:absolute!important;left:0!important;top:0!important;width:190mm!important;min-width:190mm!important;max-width:190mm!important;height:auto!important;min-height:0!important;box-sizing:border-box!important;margin:0!important;margin-top:0!important;padding:0!important;padding-top:0!important;transform:none!important;background:#fff!important;color:#000!important;align-self:flex-start!important;justify-content:flex-start!important;align-items:flex-start!important;flex:none!important}#fnsA4PrintCapture.receipt{display:block!important;position:relative!important;top:0!important;left:0!important;margin:0!important;padding:0!important;min-height:0!important;height:auto!important;align-self:flex-start!important} #fnsA4PrintCapture .receipt-head img{width:58mm!important;max-width:100%!important;max-height:38mm!important;height:auto!important;object-fit:contain!important}#fnsA4PrintCapture .receipt-watermark{display:block!important;visibility:visible!important;position:absolute!important;left:50%!important;top:50%!important;width:120mm!important;max-width:none!important;height:auto!important;opacity:.18!important;z-index:0!important;transform-origin:center center!important;transform:translate(-50%,-50%) rotate(-30deg)!important;pointer-events:none!important}#fnsA4PrintCapture>*:not(.receipt-watermark){position:relative;z-index:1}#fnsA4PrintCapture .receipt-item th,#fnsA4PrintCapture .receipt-item td{overflow-wrap:normal!important;word-break:normal!important}';
       document.head.appendChild(style);document.body.appendChild(clone);
       const a4Logo=clone.querySelector('.receipt-head img');
       const a4Mark=clone.querySelector('.receipt-watermark');
       if(a4Logo){try{if(a4Logo.decode)await a4Logo.decode();}catch(_){a4Logo.src='../fns_logo.webp';try{if(a4Logo.decode)await a4Logo.decode();}catch(__){}}}
       if(a4Mark&&a4Logo){a4Mark.src=a4Logo.currentSrc||a4Logo.src;try{if(a4Mark.decode)await a4Mark.decode();}catch(_){}}
       // A percentage top on an auto-height receipt is unreliable; center on measured height.
       if(a4Mark){a4Mark.style.position='absolute';a4Mark.style.top=(clone.scrollHeight/2)+'px';a4Mark.style.left='50%';}
       const canvas=await window.html2canvas(clone,{scale:3,backgroundColor:'#fff',useCORS:true,logging:false,x:0,y:0,scrollX:0,scrollY:0,width:clone.scrollWidth,height:clone.scrollHeight,windowWidth:794,windowHeight:Math.max(1200,clone.scrollHeight+100)});
       const imageData=canvas.toDataURL('image/png').split(',')[1];
       if(!imageData) throw new Error('A4 image create nahi hui.');
       FnsPrinter.postMessage(JSON.stringify({action:'printA4Receipt',imageData:imageData}));
     } catch(e) {
       FnsPrinter.postMessage(JSON.stringify({action:'captureError',message:String(e&&e.message||e)}));
     } finally {
       if(clone&&clone.parentNode)clone.parentNode.removeChild(clone);
       if(style&&style.parentNode)style.parentNode.removeChild(style);
     }
     return;
   }
   if (window.__fnsThermalPrintPending) return;
   const source = document.querySelector('#invoiceContent .receipt-thermal');
   if (!source) { alert('Thermal bill content nahi mila.'); return; }
   window.__fnsThermalPrintPending = true;
   let clone=null,style=null;
   try{
     let tries=0;
     while(!window.html2canvas && tries++<40) await new Promise(r=>setTimeout(r,150));
     if(!window.html2canvas) throw new Error('Thermal print library load nahi hui.');
     clone=source.cloneNode(true);
     clone.id='fnsThermalPrintCapture';
     clone.style.cssText='position:absolute;left:0;top:0;width:72mm;min-width:72mm;max-width:72mm;margin:0;padding:0;background:#fff;color:#000;display:block!important;visibility:visible;overflow:visible;z-index:99999';
     style=document.createElement('style');
     style.textContent='#fnsThermalPrintCapture{display:block!important;visibility:visible!important;position:absolute!important;left:0!important;top:0!important;width:72mm!important;min-width:72mm!important;max-width:72mm!important;height:auto!important;margin:0!important;padding:0!important;transform:none!important;line-height:1.2!important} #fnsThermalPrintCapture .receipt-head img{width:46mm!important;max-width:48mm!important;max-height:30mm!important;height:auto!important;object-fit:contain!important;image-rendering:auto!important;filter:none!important}#fnsThermalPrintCapture .receipt-meta{display:block!important;font-size:10px!important;line-height:1.25!important}#fnsThermalPrintCapture .receipt-meta>div{display:block!important;width:100%!important;white-space:normal!important;overflow-wrap:normal!important;margin:1px 0!important} #fnsThermalPrintCapture .receipt-item.receipt-simple{width:100%!important;box-sizing:border-box!important;table-layout:fixed!important;font-size:7.2px!important;line-height:1.15!important;margin:5px 0!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th,#fnsThermalPrintCapture .receipt-item.receipt-simple td{font-size:7.2px!important;padding:1.2px .4px!important;box-sizing:border-box!important;white-space:normal!important;overflow:visible!important;overflow-wrap:break-word!important;word-break:normal!important;text-overflow:clip!important;vertical-align:middle!important;text-align:center!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(1),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(1){width:6%!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(2),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(2){width:29%!important;text-align:left!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(3),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(3){width:8%!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(4),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(4){width:13%!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(5),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(5){width:13%!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(6),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(6){width:12%!important}#fnsThermalPrintCapture .receipt-item.receipt-simple th:nth-child(7),#fnsThermalPrintCapture .receipt-item.receipt-simple td:nth-child(7){width:19%!important}#fnsThermalPrintCapture .receipt-total{margin-top:6px!important;text-align:center!important;line-height:1.25!important}#fnsThermalPrintCapture .receipt-grand-total{display:block!important;text-align:center!important;margin-top:2px!important} #fnsThermalPrintCapture .receipt-watermark{width:58mm!important;max-width:none!important;height:auto!important;opacity:.18!important;display:block!important;visibility:visible!important;position:absolute!important;left:50%!important;top:50%!important;z-index:0!important;transform-origin:center center!important;transform:translate(-50%,-50%) rotate(-30deg)!important;pointer-events:none!important}';
     document.head.appendChild(style);document.body.appendChild(clone);
     const logoImg=clone.querySelector('.receipt-head img');
     if(logoImg){
       try{if(logoImg.decode)await logoImg.decode();}
       catch(_){logoImg.src='../fns_logo.webp';try{if(logoImg.decode)await logoImg.decode();}catch(__){}}
     }
     const watermarkImg=clone.querySelector('.receipt-watermark');
     if(watermarkImg&&logoImg){watermarkImg.src=logoImg.currentSrc||logoImg.src;try{if(watermarkImg.decode)await watermarkImg.decode();}catch(_){}}
     await Promise.all(Array.from(clone.querySelectorAll('img')).filter(img=>img!==logoImg&&img!==watermarkImg).map(img=>img.decode?img.decode().catch(()=>{}):Promise.resolve()));
     // Center watermark using the final measured dynamic thermal receipt height.
     if(watermarkImg){watermarkImg.style.position='absolute';watermarkImg.style.top=(clone.scrollHeight/2)+'px';watermarkImg.style.left='50%';}
     const canvas=await window.html2canvas(clone,{scale:4,backgroundColor:'#fff',useCORS:true,logging:false,x:0,y:0,scrollX:0,scrollY:0,width:clone.scrollWidth,height:clone.scrollHeight,windowWidth:320,windowHeight:Math.max(1200,clone.scrollHeight+100)});
     const imageData=canvas.toDataURL('image/png').split(',')[1];
     if(!imageData)throw new Error('Thermal bill image create nahi hui.');
     const status=document.getElementById('fnsPrinterStatus');
     if(status)status.textContent='80mm thermal bill printer ko bheja ja raha hai...';
     FnsPrinter.postMessage(JSON.stringify({action:(thermalAction || 'printReceipt'),imageData:imageData}));
   }catch(e){
     window.__fnsThermalPrintPending=false;
     const msg=String(e&&e.message||e);
     const status=document.getElementById('fnsPrinterStatus');
     if(status)status.textContent='Thermal print error: '+msg;
     alert('Thermal print error: '+msg);
   }finally{
     if(clone&&clone.parentNode)clone.parentNode.removeChild(clone);
     if(style&&style.parentNode)style.parentNode.removeChild(style);
   }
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
        // Listing already-paired devices requires CONNECT permission, not SCAN.
        final permission = await Permission.bluetoothConnect.request();
        if (!permission.isGranted) { await _sendToPage({'connected': printerConnected, 'message': 'Nearby devices permission allow karein, phir dobara scan karein.'}); return; }
        if (!await PrintBluetoothThermal.bluetoothEnabled) { await _sendToPage({'connected': printerConnected, 'message': 'Mobile ka Bluetooth ON karein.'}); return; }
        final paired = await PrintBluetoothThermal.pairedBluetooths;
        final devices = paired.map((d) => {'name': d.name, 'mac': d.macAdress}).toList();
        await _sendToPage({'connected': printerConnected, 'message': 'Paired devices: ' + devices.length.toString(), 'devices': devices});
      } else if (action == 'connect') {
        final permission = await Permission.bluetoothConnect.request();
        if (!permission.isGranted) { await _sendToPage({'connected': false, 'message': 'Nearby devices permission allow nahi hui.'}); return; }
        if (printerBusy) return;
        _setPrinterBusy(true);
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
        _setPrinterBusy(false);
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
      } else if (action == 'printA4Receipt') {
        if (printerBusy) {
          await _sendToPage({'connected': printerConnected, 'busy': true, 'message': 'Print pehle se process ho raha hai; duplicate request rok di gayi.'});
          return;
        }
        _setPrinterBusy(true);
        try {
          final imageData = (data['imageData'] ?? '').toString();
          if (imageData.isEmpty) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'A4 invoice image data nahi mila.'});
            return;
          }
          final imageBytes = base64Decode(imageData);
          final invoiceImage = img.decodeImage(imageBytes);
          if (invoiceImage == null) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'A4 invoice image decode nahi hui.'});
            return;
          }
          // Keep the full captured invoice canvas. Cropping around the diagonal
          // watermark cuts the header and makes the A4 bill appear to start mid-page.
          final croppedBytes = Uint8List.fromList(img.encodePng(invoiceImage));
          final document = pw.Document();
          document.addPage(pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Container(
              width: PdfPageFormat.a4.width,
              height: PdfPageFormat.a4.height,
              alignment: pw.Alignment.topLeft,
              padding: pw.EdgeInsets.zero,
              child: pw.Align(
                alignment: pw.Alignment.topLeft,
                child: pw.Image(
                  pw.MemoryImage(croppedBytes),
                  width: 190 * PdfPageFormat.mm,
                  fit: pw.BoxFit.fitWidth,
                ),
              ),
            ),
          ));
          final printed = await Printing.layoutPdf(
            name: 'FNS POS Invoice',
            onLayout: (_) async => document.save(),
          );
          await _sendToPage({
            'connected': printerConnected,
            'busy': false,
            'message': printed ? 'A4 bill Android print dialog ko bhej diya gaya.' : 'A4 print cancel kar di gayi.',
          });
        } finally {
          _setPrinterBusy(false);
        }
} else if (action == 'previewThermalReceipt' || action == 'downloadThermalReceipt') {
        final imageData = (data['imageData'] ?? '').toString();
        if (imageData.isEmpty) {
          await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Thermal bill image data nahi mila.'});
          return;
        }
        try {
          final imageBytes = base64Decode(imageData);
          final receiptImage = img.decodeImage(imageBytes);
          if (receiptImage == null) throw Exception('Thermal bill image decode nahi hui.');
          final pdfWidth = 80 * PdfPageFormat.mm;
          final pdfHeight = (pdfWidth * receiptImage.height / receiptImage.width).toDouble();
          final document = pw.Document();
          document.addPage(pw.Page(
            pageFormat: PdfPageFormat(pdfWidth, pdfHeight, marginAll: 0),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Image(pw.MemoryImage(imageBytes), width: pdfWidth, height: pdfHeight, fit: pw.BoxFit.fill),
          ));
          final pdfBytes = await document.save();
          if (action == 'previewThermalReceipt') {
            if (!mounted) return;
            await showDialog<void>(
              context: context,
              builder: (dialogContext) => Dialog.fullscreen(
                child: Scaffold(
                  appBar: AppBar(
                    title: const Text('80mm Thermal Bill Preview'),
                    actions: [
                      IconButton(
                        tooltip: 'Download / Share PDF',
                        icon: const Icon(Icons.download),
                        onPressed: () => Printing.sharePdf(
                          bytes: pdfBytes,
                          filename: 'FNS-POS-Thermal-Bill.pdf',
                        ),
                      ),
                    ],
                  ),
                  body: PdfPreview(
                    build: (_) async => pdfBytes,
                    canChangePageFormat: false,
                    canChangeOrientation: false,
                    allowPrinting: true,
                    allowSharing: true,
                    pdfFileName: 'FNS-POS-Thermal-Bill.pdf',
                  ),
                ),
              ),
            );
          } else {
            await Printing.sharePdf(bytes: pdfBytes, filename: 'FNS-POS-Thermal-Bill.pdf');
          }
        } catch (e) {
          await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Thermal PDF error: $e'});
          return;
        }
        await _sendToPage({
          'connected': printerConnected,
          'busy': false,
          'message': action == 'previewThermalReceipt'
              ? 'Thermal preview ready.'
              : 'Thermal PDF share/download ready.',
        });
      } else if (action == 'printReceipt') {
        if (printerBusy) {
          await _sendToPage({'connected': printerConnected, 'busy': true, 'message': 'Print pehle se process ho raha hai; duplicate request rok di gayi.'});
          return;
        }
        _setPrinterBusy(true);
        try {
          if (!await _ensurePrinterConnected()) {
            await _sendToPage({'connected': false, 'busy': false, 'message': 'Printer connected nahi hai. Settings mein connect karein.'});
            return;
          }
          final imageData = (data['imageData'] ?? '').toString();
          if (imageData.isEmpty) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Thermal receipt image data nahi mila.'});
            return;
          }
          final receiptImageBytes = base64Decode(imageData);
          final receiptImage = img.decodeImage(receiptImageBytes);
          if (receiptImage == null) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Thermal receipt image decode nahi hui.'});
            return;
          }
          // The WebView already captured the receipt at its thermal layout width.
          // Crop and send that image directly as ESC/POS; do not rasterize it through PDF again.
          final profile = await CapabilityProfile.load().timeout(const Duration(seconds: 8));
          final generator = Generator(PaperSize.mm80, profile);
          final bytes = <int>[]..addAll(generator.reset());
          var minX = receiptImage.width, minY = receiptImage.height, maxX = -1, maxY = -1;
          for (var y = 0; y < receiptImage.height; y += 2) {
            for (var x = 0; x < receiptImage.width; x += 2) {
              final pixel = receiptImage.getPixel(x, y);
              if (pixel.r < 238 || pixel.g < 238 || pixel.b < 238) {
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
              }
            }
          }
          if (maxX < minX || maxY < minY) {
            await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Receipt mein print hone wala content nahi mila.'});
            return;
          }
          minX = (minX - 8).clamp(0, receiptImage.width - 1).toInt();
          minY = (minY - 8).clamp(0, receiptImage.height - 1).toInt();
          maxX = (maxX + 8).clamp(0, receiptImage.width - 1).toInt();
          maxY = (maxY + 8).clamp(0, receiptImage.height - 1).toInt();
          final cropped = img.copyCrop(receiptImage, x: minX, y: minY,
            width: maxX - minX + 1, height: maxY - minY + 1);
          // Resize first, then apply a final black/white threshold. Thresholding before
          // interpolation creates grey anti-aliased edges that can print fuzzy on ESC/POS.
          final thermalImage = img.copyResize(cropped, width: 576,
            interpolation: img.Interpolation.linear);
          for (var y = 0; y < thermalImage.height; y++) {
            for (var x = 0; x < thermalImage.width; x++) {
              final pixel = thermalImage.getPixel(x, y);
              final luminance = (pixel.r * 299 + pixel.g * 587 + pixel.b * 114) ~/ 1000;
              const bayer = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]];
              final ditherThreshold = bayer[y % 4][x % 4] * 16 + 8;
              // Keep solid text/logo strokes black; dither lighter watermark pixels so
              // the faint diagonal mark survives the 1-bit thermal conversion.
              final black = luminance < 165 || (luminance < 250 && luminance < ditherThreshold);
              final value = black ? 0 : 255;
              thermalImage.setPixelRgb(x, y, value, value, value);
            }
          }
          bytes.addAll(List<int>.from(generator.image(thermalImage, align: PosAlign.center)));
          bytes.addAll(generator.feed(0));
          // Cut exactly after the final rendered receipt line; unsupported cutters ignore this command.
          bytes.addAll([0x1D, 0x56, 0x00]);
          var ok = true;
          for (var offset = 0; offset < bytes.length; offset += 512) {
            final packetEnd = (offset + 512 < bytes.length) ? offset + 512 : bytes.length;
            final packet = List<int>.from(bytes.sublist(offset, packetEnd));
            final sent = await PrintBluetoothThermal.writeBytes(packet).timeout(
              const Duration(seconds: 25), onTimeout: () => false,
            );
            if (!sent) { ok = false; break; }
            // Small Bluetooth SPP packets with a pause avoid overrunning printer buffers.
            await Future.delayed(const Duration(milliseconds: 20));
          }
          await _sendToPage({'connected': ok, 'busy': false, 'message': ok ? '80mm thermal bill printer ko send ho gaya.' : 'Bill ka data printer tak poora nahi pohancha. Dobara try karein.'});
        } finally {
          _setPrinterBusy(false);
        }
      }
    } catch (e) { _setPrinterBusy(false); await _sendToPage({'connected': printerConnected, 'busy': false, 'message': 'Printer error: $e'}); }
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
