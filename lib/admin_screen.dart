import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle, SystemNavigator, NetworkAssetBundle;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:share_plus/share_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image/image.dart' as img;
import 'admin_limit_screen.dart';

String cleanFNSInvoiceItemName(dynamic value) => value.toString().replaceFirst(RegExp(r'^\s*\[\d+\]\s*'), '');

String formatFNSOrderNumber(dynamic value) {
  final number = int.tryParse((value ?? '').toString());
  return number == null ? (value ?? '-').toString() : number.toString().padLeft(4, '0');
}

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});
  @override State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  int tab = 0;
  int orderStatusTab = 0;
  String search = '';
  static const List<String> productCategories = ['General Items','Syrup','Tablet','Capsule','Injection','Sachet','Surgical','BP Monitor','Glucometer','Stethoscope','Medical Equipment','Other'];
  String selectedProductCategory = 'All';
  final ScrollController welcomeController = ScrollController();
  Timer? welcomeTimer;

  @override
  void initState() {
    super.initState();
    _loadSavedPrinter();
    welcomeTimer = Timer.periodic(const Duration(milliseconds: 35), (_) {
      if (!welcomeController.hasClients) return;
      final max = welcomeController.position.maxScrollExtent;
      if (max <= 0) return;
      if (welcomeController.offset >= max) {
        welcomeController.jumpTo(0);
      } else {
        welcomeController.jumpTo(welcomeController.offset + 1);
      }
    });
  }

  final cart = <String, Map<String, dynamic>>{};
  final customer = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();
  final discount = TextEditingController(text: '0');
  final advanceTaxPercent = TextEditingController(text: '0.5');
  bool busy = false;
  String? selectedPrinterMac;
  String? selectedPrinterName;
  bool printerConnecting = false;
  bool thermalPrintBusy = false;

  @override void dispose() {
    welcomeTimer?.cancel();
    welcomeController.dispose();
    customer.dispose(); phone.dispose(); address.dispose(); discount.dispose(); advanceTaxPercent.dispose(); super.dispose();
  }

  Widget header() => StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(stream: FirebaseFirestore.instance.collection('app_settings').doc('business').snapshots(), builder: (context, snap) { final logoUrl=(snap.data?.data()?['logoUrl'] ?? '').toString(); return Column(children: [
    Container(height:44,width:double.infinity,color:Colors.blue.shade800,
      child:ListView(controller:welcomeController,scrollDirection:Axis.horizontal,physics:const NeverScrollableScrollPhysics(),children:const [
        Center(child:Padding(padding:EdgeInsets.symmetric(horizontal:16),child:Text(
          'BABA FALAK NAZ & SONS TRADERS  |  WELCOME TO FNS TRADERS  |  بابا فلک ناز رحمۃ اللّٰہ علیہ اینڈ سنز ٹریڈرز',
          style:TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold))))
      ])),
    Container(width:double.infinity,color:Colors.green.shade700,padding:const EdgeInsets.all(8),
      child:const Text('مَا شَاءَ اللّٰهُ لَا قُوَّةَ إِلَّا بِاللّٰهِ',textAlign:TextAlign.center,
        style:TextStyle(color:Colors.white,fontWeight:FontWeight.bold))),
    Card(margin:const EdgeInsets.all(10),elevation:4,clipBehavior:Clip.antiAlias,
      child:SizedBox(width:double.infinity,height:180,child:Padding(padding:const EdgeInsets.all(6),
        child: logoUrl.isNotEmpty ? Image.network(logoUrl,fit:BoxFit.contain,errorBuilder:(context,error,stackTrace)=>Image.asset('fns_logo.webp',fit:BoxFit.contain)) : Image.asset('fns_logo.webp',fit:BoxFit.contain,
          errorBuilder:(context,error,stackTrace)=>const Center(child:Text('FNS TRADERS',style:TextStyle(fontSize:34,fontWeight:FontWeight.bold,color:Colors.blue))))))),
  ]); });

  Future<void> _loadSavedPrinter() async {
    final prefs = await SharedPreferences.getInstance();
    final mac = prefs.getString('fns_pos_printer_mac');
    final name = prefs.getString('fns_pos_printer_name');
    if (!mounted) return;
    setState(() {
      selectedPrinterMac = mac;
      selectedPrinterName = name;
    });
  }

  // Known Black Copper M80-LL paired device; Android shows it as "Bluetooth Printer".
  static const String _thermalPrinterMac = '66:22:51:B6:2E:63';
  static const String _thermalPrinterDisplayName = 'Bluetooth Printer';

  Future<void> connectThermalPrinter() async {
    if (printerConnecting) return;
    setState(() => printerConnecting = true);
    try {
      // Paired-device listing uses BLUETOOTH_CONNECT; SCAN is unnecessary here.
      final cp = await Permission.bluetoothConnect.request();
      if (!cp.isGranted) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nearby devices permission Allow karein.'))); return; }
      if (!await PrintBluetoothThermal.bluetoothEnabled) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mobile Bluetooth ON karein.'))); return; }
      final paired = await PrintBluetoothThermal.pairedBluetooths.timeout(const Duration(seconds: 12));
      if (paired.isEmpty) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Android Bluetooth Settings mein Bluetooth Printer ko pair karein.'))); return; }
      BluetoothInfo? selected;
      // Prefer the previously saved printer so Admin reconnects to the same device.
      final savedMac = selectedPrinterMac?.trim().toUpperCase();
      if (savedMac != null && savedMac.isNotEmpty) {
        for (final d in paired) {
          if (d.macAdress.trim().toUpperCase() == savedMac) { selected = d; break; }
        }
      }
      if (selected == null) {
        for (final d in paired) {
          if (d.name.trim().toLowerCase() == 'bluetooth printer') { selected = d; break; }
        }
      }
      if (selected == null && paired.length == 1) selected = paired.first;
      if (selected == null) {
        selected = await showDialog<BluetoothInfo>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('Bluetooth Printer select karein'),
          content: SizedBox(width: double.maxFinite, child: ListView(shrinkWrap: true, children: paired.map((d) => ListTile(
            leading: const Icon(Icons.print), title: Text(d.name), subtitle: Text(d.macAdress), onTap: () => Navigator.pop(ctx, d),
          )).toList())),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
        ));
      }
      if (selected == null) return;
      var ok = await PrintBluetoothThermal.connectionStatus;
      if (!ok) {
        ok = await PrintBluetoothThermal.connect(macPrinterAddress: selected.macAdress).timeout(const Duration(seconds: 25), onTimeout: () => false);
      }
      if (!ok) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('"'+selected.name+'" connect nahi hua. Android Bluetooth Settings mein is device ko Forget karke dobara Pair karein.'))); return; }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('fns_pos_printer_mac', selected.macAdress);
      await prefs.setString('fns_pos_printer_name', selected.name);
      if (mounted) { setState(() { selectedPrinterMac = selected!.macAdress; selectedPrinterName = selected!.name; }); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('"'+selected.name+'" successfully connect ho gaya.'))); }
    } on TimeoutException {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bluetooth printer response nahi de raha. Printer aur phone ka Bluetooth OFF/ON karke dobara try karein.')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Bluetooth error: $e'))); }
    finally { if (mounted) setState(() => printerConnecting = false); }
  }

  Future<void> testThermalPrinter() async {
    try {
      await connectThermalPrinter();
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Printer connect nahi hua. Pehle printer connect karein.')),
        );
        return;
      }
      final testBytes = <int>[
        0x1B, 0x40, // initialise printer
        0x1B, 0x61, 0x01, // centre align
        ...'FNS TRADERS\n'.codeUnits,
        ...'THERMAL PRINTER TEST\n'.codeUnits,
        ...'Black Copper M80-LL\n'.codeUnits,
        0x1B, 0x61, 0x00, // left align
        ...'Bluetooth connection OK\n\n\n'.codeUnits,
        0x1D, 0x56, 0x00, // full cut (ignored by printers without cutter)
      ];
      final printed = await PrintBluetoothThermal.writeBytes(testBytes);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(printed ? 'Test bill printer ko send ho gaya.' : 'Test print send nahi hua. Printer check karein.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Test print error: $e')),
      );
    }
  }

  Future<void> disconnectThermalPrinter() async {
    try {
      final disconnected = await PrintBluetoothThermal.disconnect;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(disconnected ? 'Thermal printer disconnect ho gaya. Saved printer dobara connect kiya ja sakta hai.' : 'Printer pehle se disconnect hai.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Disconnect error: $e')),
      );
    }
  }

  Future<void> productForm({String? id, Map<String,dynamic>? data}) async {
    final name = TextEditingController(text: data?['name']?.toString() ?? '');
    final barcode = TextEditingController(text: data?['barcode']?.toString() ?? '');
    final netRate = TextEditingController(text: (data?['netRate'] ?? '').toString());
    final discountRate = TextEditingController(text: (data?['discountRate'] ?? 0).toString());
    final price = TextEditingController(text: (data?['retailPrice'] ?? data?['price'] ?? '').toString());
    final stock = TextEditingController(text: data?['stock']?.toString() ?? '0');
    final lowStock = TextEditingController(text: (data?['lowStock'] ?? 5).toString());
    final contentSize = TextEditingController(text: (data?['contentSize'] ?? '').toString());
    final contentUnit = TextEditingController(text: (data?['contentUnit'] ?? 'ml').toString());
    final baseUnit = TextEditingController(text: (data?['baseUnit'] ?? '').toString());
    final pack = TextEditingController(text: (data?['pack'] ?? '').toString());
    final unitsPerStrip = TextEditingController(text: (data?['unitsPerStrip'] ?? 10).toString());
    final stripsPerBox = TextEditingController(text: (data?['stripsPerBox'] ?? '').toString());
    final looseRate = TextEditingController(text: (data?['looseRate'] ?? data?['netRate'] ?? '').toString());
    String category = productCategories.contains(data?['category']) ? data!['category'].toString() : 'Other';
    String? imageUrl = data?['imageUrl']?.toString();
    Uint8List? bytes;
    bool saving = false;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: Text(id == null ? 'Add product' : 'Edit product'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (bytes != null) Image.memory(bytes!, height: 90) else if (imageUrl != null && imageUrl!.isNotEmpty)
          Image.network(imageUrl!, height: 90, errorBuilder: (_,__,___)=>const Icon(Icons.image_not_supported,size:55))
          else const Icon(Icons.inventory_2, size: 50),
        TextButton.icon(onPressed: saving ? null : () async {
          final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 75, maxWidth: 1200);
          if (x != null) { bytes = await x.readAsBytes(); setD(() {}); }
        }, icon: const Icon(Icons.photo_library), label: const Text('Choose picture')),
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Product name')),
        TextField(controller: barcode, decoration: const InputDecoration(labelText: 'Barcode / SKU')),
        DropdownButtonFormField<String>(
          value: category,
          decoration: const InputDecoration(labelText: 'Category'),
          items: productCategories.map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
          onChanged: saving ? null : (value) { if (value != null) setD(() { category = value; if (value == 'Syrup') { baseUnit.text = 'ml'; pack.text = 'Bottle'; } else if (value == 'Tablet') { baseUnit.text = 'tablet'; } else if (value == 'Capsule') { baseUnit.text = 'capsule'; } }); },
        ),
        TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'MRP / Retail Price (Rs.)')),
        TextField(controller: netRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Sale Rate (Rs.)')),
        TextField(controller: discountRate, keyboardType: const TextInputType.numberWithOptions(decimal: false), decoration: const InputDecoration(labelText: 'Customer discount per item (Rs.)')),
        TextField(controller: stock, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Item Quantity / Stock')),
        TextField(controller: lowStock, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Low Stock Alert Quantity')),
        if (category == 'Syrup') ...[
          TextField(controller: contentSize, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Bottle Size (ml)')),
          TextField(controller: baseUnit, decoration: const InputDecoration(labelText: 'Stock Unit (ml)')),
          TextField(controller: looseRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Loose Sale Rate (Rs. per ml)')),
        ] else if (category == 'Tablet' || category == 'Capsule') ...[
          TextField(controller: unitsPerStrip, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: category == 'Tablet' ? 'Tablets per Strip' : 'Capsules per Strip')),
          TextField(controller: stripsPerBox, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Strips per Box')),
          Builder(builder: (_) { final units = (int.tryParse(unitsPerStrip.text) ?? 0) * (int.tryParse(stripsPerBox.text) ?? 0); return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Total units per box: $units')); }),
          TextField(controller: baseUnit, decoration: InputDecoration(labelText: category == 'Tablet' ? 'Stock / Loose Unit (tablet)' : 'Stock / Loose Unit (capsule)')),
          TextField(controller: looseRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Loose Sale Rate (Rs. per tablet/capsule)')),
        ] else if (category == 'Injection') ...[
          TextField(controller: contentSize, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Injection Volume / Content')),
          TextField(controller: contentUnit, decoration: const InputDecoration(labelText: 'Content Unit (e.g. ml)')),
          TextField(controller: baseUnit, decoration: const InputDecoration(labelText: 'Stock Unit (e.g. vial)')),
        ] else ...[
          TextField(controller: pack, decoration: const InputDecoration(labelText: 'Packing / Sale Unit (e.g. Box, Bottle, Piece)')),
          TextField(controller: unitsPerStrip, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Units in One Pack')),
          TextField(controller: baseUnit, decoration: const InputDecoration(labelText: 'Stock / Loose Sale Unit')),
          TextField(controller: looseRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Loose Sale Rate (Rs. per unit)')),
        ],
      ])),
      actions: [
        TextButton(onPressed: saving ? null : ()=>Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: saving ? null : () async {
          final p = double.tryParse(price.text.trim());
          final n = double.tryParse(netRate.text.trim().isEmpty ? (price.text.trim().isEmpty ? '0' : price.text.trim()) : netRate.text.trim());
          final s = int.tryParse(stock.text.trim());
          final low = int.tryParse(lowStock.text.trim());
          final d = int.tryParse(discountRate.text.trim()) ?? 0;
          if (name.text.trim().isEmpty || p == null || p < 0 || n == null || n < 0 || s == null || s < 0 || low == null || low < 0 || d < 0 || d > n) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Name, MRP, sale rate aur stock ki valid value likhein.'))); return;
          }
          setD(()=>saving=true);
          try {
            if (bytes != null) {
              final ref = FirebaseStorage.instance.ref('products/${DateTime.now().millisecondsSinceEpoch}_${name.text.trim().replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}.jpg');
              await ref.putData(bytes!, SettableMetadata(contentType: 'image/jpeg'));
              imageUrl = await ref.getDownloadURL();
            }
            final payload = <String,dynamic>{'name':name.text.trim(),'barcode':barcode.text.trim(),'category':category,'netRate':n,'discountRate':d,'retailPrice':p,'price':p,'stock':s,'lowStock':low,'contentSize':double.tryParse(contentSize.text.trim()) ?? 0,'contentUnit':contentUnit.text.trim(),'baseUnit':baseUnit.text.trim(),'pack':pack.text.trim(),'unitsPerStrip':int.tryParse(unitsPerStrip.text.trim()) ?? 0,'stripsPerBox':int.tryParse(stripsPerBox.text.trim()) ?? 0,'unitsPerBox':(int.tryParse(unitsPerStrip.text.trim()) ?? 0)*(int.tryParse(stripsPerBox.text.trim()) ?? 0),'unitsPerPack':int.tryParse(unitsPerStrip.text.trim()) ?? 1,'looseRate':double.tryParse(looseRate.text.trim()) ?? n,'imageUrl':imageUrl ?? '', 'updatedAt':FieldValue.serverTimestamp()};
            if (id == null) { payload['createdAt'] = FieldValue.serverTimestamp(); await FirebaseFirestore.instance.collection('products').add(payload); }
            else { await FirebaseFirestore.instance.collection('products').doc(id).update(payload); }
            if (ctx.mounted) Navigator.pop(ctx);
          } catch(e) {
            setD(()=>saving=false);
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save nahi hua: $e')));
          }
        }, child: saving ? const SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2)) : const Text('Save')),
      ],
    )));
    name.dispose(); barcode.dispose(); price.dispose(); netRate.dispose(); discountRate.dispose(); stock.dispose(); lowStock.dispose(); contentSize.dispose(); contentUnit.dispose(); baseUnit.dispose(); pack.dispose(); unitsPerStrip.dispose(); stripsPerBox.dispose(); looseRate.dispose();
  }

  Future<void> deleteProduct(String id, Map<String,dynamic> data) async {
    final name = (data['name'] ?? 'this product').toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text('Kya aap "$name" ko product list se delete karna chahte hain? Yeh action undo nahi hoga.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final imageUrl = (data['imageUrl'] ?? '').toString();
      await FirebaseFirestore.instance.collection('products').doc(id).delete();
      cart.remove(id);
      if (imageUrl.isNotEmpty) {
        try { await FirebaseStorage.instance.refFromURL(imageUrl).delete(); } catch (_) {}
      }
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"$name" delete ho gaya.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Product delete nahi hua: $e')),
      );
    }
  }

  int get subtotal => cart.values.fold(0, (n,p)=>n+(p['price'] as int)*(p['qty'] as int));
  int get itemDiscountTotal => cart.values.fold(0, (n,p)=>n+(((p['itemDiscount'] ?? 0) as num).toInt()*(p['qty'] as int)));
  int get taxableTotal => (subtotal - itemDiscountTotal - (int.tryParse(discount.text) ?? 0)).clamp(0, 1<<31);
  double get advanceTaxRate => (double.tryParse(advanceTaxPercent.text) ?? 0).clamp(0, 100).toDouble();
  int get advanceTaxAmount => (taxableTotal * advanceTaxRate / 100).round();
  int get finalTotal => taxableTotal;

  Future<bool> _printThermalDirect({
    required String businessName, required String legalName,
    required String businessAddress, required String businessPhone,
    required String invoiceNo, required DateTime date,
    required List<Map<String, dynamic>> items, required int billSubtotal,
    required int itemDiscounts, required int billDiscount, required int total,
    double taxPercent=0, int taxAmount=0, int paid=0, int oldBalance=0,
    String logoUrl='', String customerName='', String customerPhone='', String customerAddress='',
    bool previewOnly=false, bool downloadOnly=false,
  }) async {
    if (!previewOnly && !downloadOnly && thermalPrintBusy) return false;
    if (!previewOnly && !downloadOnly) thermalPrintBusy=true;
    try {
      if (!previewOnly && !downloadOnly) {
      // Android 12+ requires BLUETOOTH_CONNECT before querying Bluetooth state.
      final permission=await Permission.bluetoothConnect.request();
      if(!permission.isGranted) {
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Nearby devices permission Allow karein.')));
        return false;
      }
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Mobile Bluetooth on karein, phir dobara print karein.')));
        return false;
      }
      final paired=await PrintBluetoothThermal.pairedBluetooths.timeout(const Duration(seconds:12));
      if(paired.isEmpty) {
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Android Bluetooth Settings mein printer pair karein.')));
        return false;
      }
      BluetoothInfo? selected;
      for(final d in paired){if(d.name.trim().toLowerCase()=='bluetooth printer'){selected=d;break;}}
      if(selected==null&&paired.length==1) selected=paired.first;
      if(selected==null) {
        selected=await showDialog<BluetoothInfo>(context:context,builder:(ctx)=>AlertDialog(
          title:const Text('Bluetooth Printer select karein'),
          content:SizedBox(width:double.maxFinite,child:ListView(shrinkWrap:true,children:paired.map((d)=>ListTile(
            leading:const Icon(Icons.print),title:Text(d.name),subtitle:Text(d.macAdress),onTap:()=>Navigator.pop(ctx,d),
          )).toList())),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))],
        ));
      }
      if(selected==null)return false;
      var connected=await PrintBluetoothThermal.connectionStatus;
      if(!connected) connected=await PrintBluetoothThermal.connect(macPrinterAddress:selected.macAdress).timeout(const Duration(seconds:25),onTimeout:()=>false);
      if(!connected) {
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('"'+selected.name+'" connect nahi hua. Printer ko dobara pair karein.')));
        return false;
      }
      final prefs=await SharedPreferences.getInstance();
      await prefs.setString('fns_pos_printer_mac',selected.macAdress);
      await prefs.setString('fns_pos_printer_name',selected.name);
      selectedPrinterMac=selected.macAdress; selectedPrinterName=selected.name;

      }
      String safe(dynamic v)=>(v??'').toString().replaceAll(RegExp(r'[\r\n]+'),' ').trim();
      Uint8List? logoBytes;
      try{if(logoUrl.trim().isNotEmpty) logoBytes=await FirebaseStorage.instance.refFromURL(logoUrl).getData(2*1024*1024);}catch(_){}
      if(logoBytes==null||logoBytes.isEmpty){try{logoBytes=(await rootBundle.load('fns_logo.webp')).buffer.asUint8List();}catch(_){}}
      // Render the exact A4 invoice PDF for thermal output so both formats share
      // the same logo, watermark, customer fields, item table and totals.
      final storeTitle=legalName.trim().isNotEmpty?legalName.trim():businessName.trim();
      // Reserve space for the fixed header, customer block, totals and footer,
      // then add measured allowance for every item row and wrapped product name.
      // The previous 80mm base could clip short receipts because it counted only
      // product-name characters and ignored the logo/header/customer/footer.
      final itemContentMm=items.fold<double>(0,(sum,item){
        final n=safe(cleanFNSInvoiceItemName(item['name']));
        final lines=n.isEmpty?1:(n.length/17).ceil().clamp(1,8).toInt();
        return sum+math.max(5.0, lines*4.2);
      });
      final customerLines=(customerName.trim().isEmpty?0:1)
          +(customerPhone.trim().isEmpty||customerPhone.trim()=='—'?0:1)
          +(customerAddress.trim().isEmpty||customerAddress.trim()=='—'?0:1);
      final businessLines=(businessAddress.trim().isEmpty?0:(businessAddress.trim().length/34).ceil())
          +(businessPhone.trim().isEmpty?0:1);
      final pageHeightMm=(103+itemContentMm+customerLines*3.8+businessLines*2.8).clamp(103,600).toDouble();
      final format=PdfPageFormat(80*PdfPageFormat.mm,pageHeightMm*PdfPageFormat.mm,marginAll:0);
      final doc=pw.Document();
      doc.addPage(pw.Page(pageFormat:format,margin:pw.EdgeInsets.zero,build:(_)=>pw.Stack(children:[
        if(logoBytes!=null&&logoBytes.isNotEmpty)
          pw.Positioned(left:0,right:0,top:0,bottom:0,
            child:pw.Center(child:pw.Transform.rotate(angle: 0.52,
              child:pw.Opacity(opacity:0.20,child:pw.Image(pw.MemoryImage(logoBytes),width:58*PdfPageFormat.mm,fit:pw.BoxFit.contain))))),
        pw.Align(alignment:pw.Alignment.topCenter,child:pw.Padding(
          padding:const pw.EdgeInsets.fromLTRB(3*PdfPageFormat.mm,3*PdfPageFormat.mm,3*PdfPageFormat.mm,2*PdfPageFormat.mm),
          child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
            if(logoBytes!=null&&logoBytes.isNotEmpty)
              pw.Center(child:pw.Image(pw.MemoryImage(logoBytes),width:46*PdfPageFormat.mm,height:27*PdfPageFormat.mm,fit:pw.BoxFit.contain)),
            pw.SizedBox(height:1*PdfPageFormat.mm),
            if(storeTitle.isNotEmpty) pw.Center(child:pw.Text(storeTitle,textAlign:pw.TextAlign.center,style:pw.TextStyle(fontSize:9,fontWeight:pw.FontWeight.bold))),
            if(businessAddress.trim().isNotEmpty) pw.Center(child:pw.Text(safe(businessAddress),textAlign:pw.TextAlign.center,style:const pw.TextStyle(fontSize:7))),
            if(businessPhone.trim().isNotEmpty) pw.Center(child:pw.Text(safe(businessPhone),textAlign:pw.TextAlign.center,style:const pw.TextStyle(fontSize:7))),
            pw.SizedBox(height:2*PdfPageFormat.mm),
            pw.Text('Bill: '+invoiceNo,style:const pw.TextStyle(fontSize:8)),
            pw.Text('Date: '+date.toString().substring(0,10),style:const pw.TextStyle(fontSize:8)),
            if(customerName.trim().isNotEmpty) pw.Text('Customer: '+safe(customerName),style:const pw.TextStyle(fontSize:8)),
            if(customerPhone.trim().isNotEmpty&&customerPhone.trim()!='—') pw.Text('Mobile: '+safe(customerPhone),style:const pw.TextStyle(fontSize:8)),
            if(customerAddress.trim().isNotEmpty&&customerAddress.trim()!='—') pw.Text('Address: '+safe(customerAddress),style:const pw.TextStyle(fontSize:8)),
            pw.SizedBox(height:2*PdfPageFormat.mm),
            pw.TableHelper.fromTextArray(
              headers:['S.No','Products','Qty','Retail','T.P','Disc%','Total'],
              data:[
                for(var index=0;index<items.length;index++)
                  [
                    (index+1).toString(),
                    safe(cleanFNSInvoiceItemName(items[index]['name'])),
                    (items[index]['qty']??0).toString(),
                    (items[index]['retailPrice']??items[index]['price']??0).toString(),
                    (items[index]['tpRate']??items[index]['purchaseRate']??0).toString(),
                    (((items[index]['price']??0) is num && (items[index]['price']??0)>0)
                      ? (((items[index]['itemDiscount']??0) as num)*100/((items[index]['price']??1) as num)).toStringAsFixed(1)
                      : '0')+'%',
                    (items[index]['amount']??items[index]['total']??0).toString(),
                  ],
              ],
              columnWidths:{
                0:const pw.FixedColumnWidth(14),
                1:const pw.FlexColumnWidth(3.2),
                2:const pw.FixedColumnWidth(18),
                3:const pw.FlexColumnWidth(1.1),
                4:const pw.FlexColumnWidth(1.0),
                5:const pw.FlexColumnWidth(1.0),
                6:const pw.FlexColumnWidth(1.3),
              },
              headerStyle:pw.TextStyle(fontSize:5.2,fontWeight:pw.FontWeight.bold),
              cellStyle:const pw.TextStyle(fontSize:5.2),
              cellAlignment:pw.Alignment.center,
              cellPadding:const pw.EdgeInsets.symmetric(horizontal:1,vertical:2),
              border:pw.TableBorder(bottom:pw.BorderSide(width:0.35)),
            ),
            pw.Divider(thickness:0.5),
            pw.SizedBox(height:2*PdfPageFormat.mm),
            pw.Center(child:pw.Text('TOTAL',style:pw.TextStyle(fontSize:11,fontWeight:pw.FontWeight.bold))),
            pw.Center(child:pw.Text('Rs. '+total.toString(),style:pw.TextStyle(fontSize:13,fontWeight:pw.FontWeight.bold))),
            pw.SizedBox(height:3*PdfPageFormat.mm),
            pw.Center(child:pw.Text('Thank you for shopping with us!',textAlign:pw.TextAlign.center,style:const pw.TextStyle(fontSize:7))),
          ]),
        )),
      ])));
      final pdfBytes=await doc.save();
      if (previewOnly) {
        if (!mounted) return false;
        await showDialog<void>(context:context,builder:(dialogContext)=>Dialog.fullscreen(
          child:Scaffold(
            appBar:AppBar(title:const Text('80mm Thermal Bill Preview'),actions:[
              IconButton(tooltip:'Download / Share PDF',icon:const Icon(Icons.download),onPressed:() async { try { await Printing.sharePdf(bytes:pdfBytes,filename:'FNS-Admin-Thermal-Bill.pdf'); } catch(e) { if(dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('Thermal PDF download error: $e'))); } }),
            ]),
            body:PdfPreview(build:(_) async=>pdfBytes,canChangePageFormat:false,canChangeOrientation:false,allowPrinting:true,allowSharing:true,pdfFileName:'FNS-Admin-Thermal-Bill.pdf'),
          ),
        ));
        return true;
      }
      if (downloadOnly) {
        await Printing.sharePdf(bytes:pdfBytes,filename:'FNS-Admin-Thermal-Bill.pdf');
        return true;
      }
      final pages=await Printing.raster(pdfBytes,pages:const[0],dpi:203).toList();
      if(pages.isEmpty) throw Exception('Thermal receipt raster create nahi hui.');
      final png=await pages.first.toPng();
      final source=img.decodeImage(png);
      if(source==null) throw Exception('Thermal receipt image decode nahi hui.');
      var minX=source.width,minY=source.height,maxX=-1,maxY=-1;
      for(var y=0;y<source.height;y+=2){for(var x=0;x<source.width;x+=2){
        final p=source.getPixel(x,y);
        if(p.r<250||p.g<250||p.b<250){if(x<minX)minX=x;if(x>maxX)maxX=x;if(y<minY)minY=y;if(y>maxY)maxY=y;}
      }}
      if(maxX<minX||maxY<minY) throw Exception('Thermal receipt mein printable content nahi mila.');
      minX=(minX-4).clamp(0,source.width-1).toInt(); minY=(minY-4).clamp(0,source.height-1).toInt();
      maxX=(maxX+4).clamp(0,source.width-1).toInt(); maxY=(maxY+4).clamp(0,source.height-1).toInt();
      final cropped=img.copyCrop(source,x:minX,y:minY,width:maxX-minX+1,height:maxY-minY+1);
      final thermal=img.copyResize(cropped,width:576,interpolation:img.Interpolation.linear);
      const bayer=[[0,8,2,10],[12,4,14,6],[3,11,1,9],[15,7,13,5]];
      for(var y=0;y<thermal.height;y++){for(var x=0;x<thermal.width;x++){
        final p=thermal.getPixel(x,y); final l=(p.r*299+p.g*587+p.b*114)~/1000;
        final t=bayer[y%4][x%4]*16+8; final black=l<165||(l<250&&l<t);
        final v=black?0:255; thermal.setPixelRgb(x,y,v,v,v);
      }}
      final profile=await CapabilityProfile.load().timeout(const Duration(seconds:10));
      final generator=Generator(PaperSize.mm80,profile);
      final bytes=<int>[]..addAll(generator.reset())..addAll(generator.image(thermal,align:PosAlign.center))..addAll(generator.feed(0))..addAll([0x1D,0x56,0x00]);
      var printed=true;
      for(var offset=0;offset<bytes.length;offset+=512){
        final end=offset+512<bytes.length?offset+512:bytes.length;
        final packet=List<int>.from(bytes.sublist(offset,end));
        final sent=await PrintBluetoothThermal.writeBytes(packet).timeout(
          const Duration(seconds:25),onTimeout:()=>false,
        );
        if(!sent){printed=false;break;}
        // Conservative SPP packet size/pacing prevents overflowing small printer buffers.
        await Future.delayed(const Duration(milliseconds:20));
      }
      if(!printed&&mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Printer connect hua, lekin bill ka data poora send nahi hua.')));
      return printed;
    }catch(e){
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Thermal print error: $e')));
      return false;
    }finally{if (!previewOnly && !downloadOnly) thermalPrintBusy=false;}
  }

  Future<void> checkout(bool thermal) async {
    if (cart.isEmpty) return;
    setState(()=>busy=true);
    final now = DateTime.now();
    final businessSnap = await FirebaseFirestore.instance.collection('app_settings').doc('business').get();
    final business = businessSnap.data() ?? <String,dynamic>{};
    final businessName = (business['businessName'] ?? 'FNS TRADERS').toString();
    final legalName = (business['legalName'] ?? 'BABA FALAK NAZ & SONS TRADERS').toString();
    final businessAddress = (business['address'] ?? 'Plot No. A-46, Sector 8/A, Bilal Colony, K.I.A Karachi').toString();
    final businessPhone = (business['phone'] ?? '0334-3738405').toString();
    final logoUrl = (business['logoUrl'] ?? '').toString();
    final tagline = (business['tagline'] ?? 'We Believe in Truth in Business').toString();
    final expiryNote = (business['expiryNote'] ?? 'Please check product expiry dates at the time of delivery.').toString();
    final footerNote = (business['footerNote'] ?? 'Please keep this bill for your records and any expiry-related claim.').toString();
    late final int invoiceNumber;
    final items = cart.entries.map((e){ final rate=e.value['price'] as int; final qty=e.value['qty'] as int; final perItemDiscount=((e.value['itemDiscount'] ?? 0) as num).toInt(); final lineAmount=(rate-perItemDiscount)*qty; return {'productId':e.key,'name':e.value['name'],'retailPrice':(e.value['retailPrice'] ?? rate) as int,'purchaseRate':(e.value['purchaseRate'] ?? 0) as int,'tpAmount':(e.value['purchaseTpAmount'] ?? e.value['tpAmount'] ?? 0) as int,'price':rate,'qty':qty,'itemDiscount':perItemDiscount,'discountAmount':perItemDiscount*qty,'amount':lineAmount,'taxAmount':0}; }).toList();
    var invoiceSaved = false;
    try {
      final invoiceCounter = FirebaseFirestore.instance.collection('counters').doc('invoices');
      invoiceNumber = await FirebaseFirestore.instance.runTransaction<int>((transaction) async {
        final counterSnapshot = await transaction.get(invoiceCounter);
        final next = ((counterSnapshot.data()?['nextNumber'] ?? 1) as num).toInt();
        transaction.set(invoiceCounter, {'nextNumber': next + 1}, SetOptions(merge: true));
        return next;
      });
      final invNo = invoiceNumber.toString();
      await FirebaseFirestore.instance.collection('invoices').add({
        'invoiceNo':invNo,'customerName':customer.text.trim(),'phone':phone.text.trim(),'address':address.text.trim(),
        'items':items,'subtotal':subtotal,'itemDiscountTotal':itemDiscountTotal,'discount':int.tryParse(discount.text) ?? 0,'total':finalTotal,
        'createdAt':FieldValue.serverTimestamp(),
      });
      // The invoice is safely stored in Firestore. Clear the cart now, independently
      // of printer availability, so a failed print cannot create a duplicate invoice.
      invoiceSaved = true;
      if (mounted) setState(() => cart.clear());
      Uint8List? logoBytes;
      try {
           if (logoUrl.isNotEmpty) {
             logoBytes = await FirebaseStorage.instance.refFromURL(logoUrl).getData(2 * 1024 * 1024);
           }
         } catch (_) {}
         if (logoBytes == null || logoBytes!.isEmpty) {
           try { logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List(); } catch (_) {}
         }
      final doc = pw.Document();
      doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.fromLTRB(24, 18, 24, 24),
        build: (_) => pw.Stack(children: [
          if (logoBytes != null) pw.Positioned(left: 0, right: 0, top: 0, bottom: 0, child: pw.Center(child: pw.Transform.rotate(angle: 0.52, child: pw.Opacity(opacity: 0.18, child: pw.Image(pw.MemoryImage(logoBytes), width: 350, fit: pw.BoxFit.contain))))),
          pw.Align(alignment: pw.Alignment.topLeft, child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (logoBytes != null) pw.Center(child: pw.Image(pw.MemoryImage(logoBytes), width: 170, height: 88, fit: pw.BoxFit.contain)),
          pw.Center(child: pw.Text(businessName, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14))),
          pw.Text(businessAddress),
          pw.Text('Phone: $businessPhone'),
          pw.Divider(), pw.Text('Bill Number: $invNo'), pw.Text('Date: ${now.toString().substring(0,10)}'), pw.Text('Time: ${now.toString().substring(11,16)}'),
          pw.Text('Customer Name: ${customer.text}'), pw.Text('Address: ${address.text}'), pw.Text('Phone: ${phone.text}'), pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: ['S.No','Products','Qty','Retail','T.P','Disc%','Total'],
            data: [
              for (var i = 0; i < items.length; i++)
                [
                  '${i + 1}',
                  cleanFNSInvoiceItemName(items[i]['name']),
                  '${items[i]['qty']}',
                  'Rs. ${items[i]['retailPrice'] ?? items[i]['price']}',
                  'Rs. ${items[i]['purchaseRate'] ?? 0}',
                  '${((items[i]['price'] as num) > 0 ? ((items[i]['itemDiscount'] as num) * 100 / (items[i]['price'] as num)) : 0).toStringAsFixed(1)}%',
                  'Rs. ${items[i]['amount']}',
                ],
            ],
            border: pw.TableBorder.all(width: 0.6),
            headerStyle: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 7),
            cellAlignment: pw.Alignment.center,
            cellPadding: const pw.EdgeInsets.all(3),
          ),
          pw.SizedBox(height: 8),
          pw.Center(child: pw.Column(children: [
            pw.Text('TOTAL', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
            pw.Text('Rs. $finalTotal', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16)),
          ])),
          pw.SizedBox(height:15), pw.Center(child:pw.Text('Please check good and expiry date, no responsibility after delivery. Thanks.')),
        ]))])));
      final invoicePdfBytes = await doc.save();
      var printSucceeded = false;
      if (thermal) {
        printSucceeded = await _printThermalDirect(
          businessName: businessName,
          legalName: legalName,
          businessAddress: businessAddress,
          businessPhone: businessPhone,
          logoUrl: logoUrl,
          invoiceNo: invNo,
          date: now,
          items: items,
          billSubtotal: subtotal,
          itemDiscounts: itemDiscountTotal,
          billDiscount: int.tryParse(discount.text) ?? 0,
          total: finalTotal,
          taxPercent: advanceTaxRate,
          taxAmount: advanceTaxAmount,
          paid: 0,
          customerName: customer.text.trim(),
          customerPhone: phone.text.trim(),
          customerAddress: address.text.trim(),
        );
      } else {
        await Printing.layoutPdf(onLayout: (_) async => invoicePdfBytes);
        printSucceeded = true;
      }
      if (mounted && !printSucceeded) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Invoice save ho gaya, lekin print nahi hua. Invoice list se dobara print karein.')));
      }
    } catch(e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(invoiceSaved ? 'Invoice save ho gaya, lekin print error: $e' : 'Invoice save error: $e')));
    } finally { if (mounted) setState(()=>busy=false); }
  }


  Future<void> reprintInvoice(Map<String, dynamic> invoice, {required bool thermal, bool previewOnly=false, bool downloadOnly=false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final settingsSnap = await FirebaseFirestore.instance.collection('app_settings').doc('business').get();
      final settings = settingsSnap.data() ?? <String,dynamic>{};
      final logoUrl = (settings['logoUrl'] ?? '').toString();
      final items = ((invoice['items'] as List?) ?? []).map((raw) {
        final m = Map<String,dynamic>.from(raw as Map);
        final qty = (m['qty'] ?? m['quantity'] ?? 0) as num;
        final rate = (m['price'] ?? m['rate'] ?? 0) as num;
        final disc = (m['itemDiscount'] ?? m['discountRate'] ?? 0) as num;
        final amount = (m['amount'] ?? qty * (rate - disc)) as num;
        final taxShare = (m['taxAmount'] ?? 0) as num;
        return <String,dynamic>{'name':(m['name'] ?? 'Item').toString(),'qty':qty.toInt(),'retailPrice':((m['retailPrice'] ?? m['retail'] ?? m['price'] ?? m['rate'] ?? 0) as num).toInt(),'purchaseRate':((m['purchaseRate'] ?? m['costRate'] ?? 0) as num).toInt(),'tpAmount':((m['tpAmount'] ?? m['purchaseTpAmount'] ?? 0) as num).toInt(),'tpRate':((m['tpRate'] ?? m['saleRate'] ?? m['purchaseRate'] ?? m['costRate'] ?? 0) as num).toInt(),'price':rate.toInt(),'itemDiscount':disc.toInt(),'amount':amount.toInt(),'taxAmount':taxShare.toInt()};
      }).toList();
      final subtotalValue = (invoice['subtotal'] ?? 0) as num;
      final itemDiscValue = (invoice['itemDiscountTotal'] ?? 0) as num;
      final billDiscValue = (invoice['discount'] ?? 0) as num;
      final totalValue = (invoice['total'] ?? 0) as num;
      final rawDate = invoice['createdAt'];
      final date = rawDate is Timestamp ? rawDate.toDate() : DateTime.now();
      final invNo = (invoice['invoiceNo'] ?? '-').toString();
      Uint8List? logoBytes;
      try { if (logoUrl.isNotEmpty) logoBytes = await FirebaseStorage.instance.refFromURL(logoUrl).getData(2 * 1024 * 1024); } catch (_) {}
      if (logoBytes == null || logoBytes.isEmpty) {
        try { logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List(); } catch (_) {}
      }
      final pdf = pw.Document();
      pdf.addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.fromLTRB(24, 18, 24, 24), build: (_) => pw.Stack(children: [
          if (logoBytes != null) pw.Positioned(left: 0, right: 0, top: 0, bottom: 0, child: pw.Center(child: pw.Transform.rotate(angle: 0.52, child: pw.Opacity(opacity: 0.18, child: pw.Image(pw.MemoryImage(logoBytes), width: 350, fit: pw.BoxFit.contain))))),
          pw.Align(
        alignment: pw.Alignment.topLeft,
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (logoBytes != null) pw.Center(child: pw.Image(pw.MemoryImage(logoBytes), width: 170, height: 88, fit: pw.BoxFit.contain)),
          pw.Center(child: pw.Text((settings['businessName'] ?? 'FNS TRADERS').toString(), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14))),
          pw.Text((settings['address'] ?? '').toString()),
          pw.Text('Phone: ${settings['phone'] ?? '0334-3738405'}'),
          pw.Divider(),
          pw.Text('Bill Number: $invNo'),
          pw.Text('Date: ${date.toString().substring(0,10)}'),
          pw.Text('Time: ${date.toString().substring(11,16)}'),
          pw.Text('Customer Name: ${invoice['customerName'] ?? ''}'),
          pw.Text('Address: ${invoice['address'] ?? ''}'),
          pw.Text('Phone: ${invoice['phone'] ?? ''}'),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: ['S.No','Products','Qty','Retail','T.P','Disc%','Total'],
            data: [
              for (var i = 0; i < items.length; i++)
                [
                  '${i + 1}',
                  cleanFNSInvoiceItemName(items[i]['name']),
                  '${items[i]['qty']}',
                  'Rs. ${items[i]['retailPrice']}',
                  'Rs. ${items[i]['purchaseRate'] ?? 0}',
                  '${((items[i]['price'] as num) > 0 ? ((items[i]['itemDiscount'] as num) * 100 / (items[i]['price'] as num)) : 0).toStringAsFixed(1)}%',
                  'Rs. ${items[i]['amount']}',
                ],
            ],
            border: pw.TableBorder.all(width: 0.6),
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 7),
            cellStyle: const pw.TextStyle(fontSize: 7),
            cellAlignment: pw.Alignment.center,
            cellPadding: const pw.EdgeInsets.all(3),
          ),
          pw.SizedBox(height: 8),
          pw.SizedBox(height: 8),
          pw.Center(child: pw.Column(children: [
            pw.Text('TOTAL', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
            pw.Text('Rs. ${totalValue.toInt()}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16)),
          ])),
          pw.SizedBox(height: 15),
          pw.Center(child: pw.Text('Please check goods & expiry date.')),
          pw.Center(child: pw.Text('No responsibility after delivery.')),
          pw.SizedBox(height: 5),
          pw.Center(child: pw.Text('THANKS', style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.SizedBox(height: 3),
          pw.Center(child: pw.Text('WE BELIEVE IN TRUTH IN BUSINESS', style: pw.TextStyle(fontSize: 8, color: PdfColors.green))),
        ],
      ))])));
      final invoicePdfBytes = await pdf.save();
      if (thermal) {
        await _printThermalDirect(
          businessName: (settings['businessName'] ?? 'FNS TRADERS').toString(),
          legalName: (settings['legalName'] ?? 'BABA FALAK NAZ & SONS TRADERS').toString(),
          businessAddress: (settings['address'] ?? '').toString(),
          businessPhone: (settings['phone'] ?? '0334-3738405').toString(),
          logoUrl: logoUrl, invoiceNo: invNo, date: date, items: items,
          billSubtotal: subtotalValue.toInt(), itemDiscounts: itemDiscValue.toInt(),
          billDiscount: billDiscValue.toInt(), total: totalValue.toInt(),
          paid: ((invoice['paid'] ?? 0) as num).toInt(),
          oldBalance: ((invoice['oldBalance'] ?? 0) as num).toInt(),
          customerName: (invoice['customerName'] ?? '').toString(),
          customerPhone: (invoice['phone'] ?? '').toString(),
          customerAddress: (invoice['address'] ?? '').toString(),
          previewOnly: previewOnly, downloadOnly: downloadOnly,
        );
      } else {
        await Printing.layoutPdf(onLayout: (_) async => invoicePdfBytes);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reprint error: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> deleteInvoice(String id) async {
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Delete invoice?'),
      content:const Text('Invoice history se delete hoga. Inventory stock change nahi hoga.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))],
    ));
    if(ok!=true)return;
    try {
      await FirebaseFirestore.instance.collection('invoices').doc(id).delete();
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Invoice deleted.')));
    } catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Delete error: $e'))); }
  }


  Future<void> _receiveAdminLedgerPayment(String name, String phoneNumber) async {
    final amountCtrl=TextEditingController();
    final noteCtrl=TextEditingController();
    final amount=await showDialog<int>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('Receive payment — $name'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:amountCtrl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Amount received (Rs.)')),
        TextField(controller:noteCtrl,decoration:const InputDecoration(labelText:'Note (optional)')),
      ]),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){final v=int.tryParse(amountCtrl.text.trim());if(v!=null&&v>0)Navigator.pop(ctx,v);},child:const Text('Save')),
      ],
    ));
    final note=noteCtrl.text.trim(); amountCtrl.dispose(); noteCtrl.dispose();
    if(amount==null)return;
    try {
      await FirebaseFirestore.instance.collection('invoices').add({
        'recordType':'ledgerPayment','customerName':name,'phone':phoneNumber,'amount':amount,'note':note,'createdAt':FieldValue.serverTimestamp(),
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Admin ledger payment save ho gayi.')));
    } catch(e) {if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Payment save nahi hui: $e')));}
  }

  Widget ledgerTab()=>StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
    stream:FirebaseFirestore.instance.collection('invoices').orderBy('createdAt',descending:true).snapshots(),
    builder:(context,snap){
      if(snap.hasError)return Center(child:Text('Ledger error: ${snap.error}'));
      if(!snap.hasData)return const Center(child:CircularProgressIndicator());
      final map=<String,Map<String,dynamic>>{};
      String key(String n,String p)=>p.trim().isNotEmpty?'phone:${p.trim()}':'name:${n.trim().toLowerCase()}';
      void addCustomer(String n,String p)=>map.putIfAbsent(key(n,p),()=>{'name':n,'phone':p,'sales':0.0,'paid':0.0,'bills':0,'payments':0});
      for(final doc in snap.data!.docs){
        final d=doc.data();final n=(d['customerName']??'').toString();final p=(d['phone']??'').toString();
        if(n.trim().isEmpty&&p.trim().isEmpty)continue;
        addCustomer(n,p);final c=map[key(n,p)]!;
        if(d['recordType']=='ledgerPayment'){
          c['paid']=(c['paid'] as double)+((d['amount']??0) as num).toDouble();
          c['payments']=(c['payments'] as int)+1;
        }else{
          c['sales']=(c['sales'] as double)+((d['total']??0) as num).toDouble();
          c['bills']=(c['bills'] as int)+1;
        }
      }
      final rows=map.values.toList()..sort((x,y)=>(x['name'] as String).compareTo(y['name'] as String));
      return Column(children:[
        const Padding(padding:EdgeInsets.all(12),child:Text('ADMIN CUSTOMER LEDGER — Admin invoices aur payments only',style:TextStyle(fontWeight:FontWeight.bold))),
        Expanded(child:rows.isEmpty?const Center(child:Text('Abhi Admin ledger khali hai.')):ListView.builder(
          padding:const EdgeInsets.all(10),itemCount:rows.length,itemBuilder:(context,i){
            final c=rows[i];final sales=c['sales'] as double;final paid=c['paid'] as double;final due=sales-paid;
            return Card(child:ListTile(isThreeLine:true,
              title:Text(c['name'].toString(),style:const TextStyle(fontWeight:FontWeight.bold)),
              subtitle:Text('Phone: ${c['phone']}\nBills: ${c['bills']} | Payments: ${c['payments']}\nSales: Rs. ${sales.toStringAsFixed(0)} | Received: Rs. ${paid.toStringAsFixed(0)}'),
              trailing:SizedBox(width:112,child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                Text('Due Rs. ${due.toStringAsFixed(0)}',style:TextStyle(fontWeight:FontWeight.bold,color:due>0?Colors.red:Colors.green)),
                TextButton(onPressed:()=>_receiveAdminLedgerPayment(c['name'].toString(),c['phone'].toString()),child:const Text('Receive')),
              ])),
            ));
          })),
      ]);
    });

  Widget invoicesTab()=>StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
    stream:FirebaseFirestore.instance.collection('invoices').orderBy('createdAt',descending:true).snapshots(),
    builder:(context,snap){
      if(snap.hasError)return Center(child:Text('Invoice history error: ${snap.error}'));
      if(!snap.hasData)return const Center(child:CircularProgressIndicator());
      final docs=snap.data!.docs.where((d)=>d.data()['recordType']!='ledgerPayment').toList();
      if(docs.isEmpty)return const Center(child:Text('Abhi koi saved invoice nahi.'));
      return ListView.builder(padding:const EdgeInsets.all(12),itemCount:docs.length,itemBuilder:(context,index){
        final d=docs[index];final data=d.data();final stamp=data['createdAt'];
        final date=stamp is Timestamp?stamp.toDate().toString().substring(0,16):'';
        return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('Invoice #${data['invoiceNo'] ?? d.id}',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
          Text('${data['customerName'] ?? 'Walk-in'} | $date'),
          Text('Items: ${(data['items'] as List?)?.length ?? 0} | Total: Rs. ${data['total'] ?? 0}'),
          Wrap(spacing:8,children:[
            TextButton.icon(onPressed:busy?null:()=>reprintInvoice(data,thermal:true),icon:const Icon(Icons.print),label:const Text('Reprint 80mm')),
                      TextButton.icon(onPressed:busy?null:()=>reprintInvoice(data,thermal:true,previewOnly:true),icon:const Icon(Icons.preview),label:const Text('Preview 80mm')),
                      TextButton.icon(onPressed:busy?null:()=>reprintInvoice(data,thermal:true,downloadOnly:true),icon:const Icon(Icons.download),label:const Text('Download 80mm PDF')),
            TextButton.icon(onPressed:busy?null:()=>reprintInvoice(data,thermal:false),icon:const Icon(Icons.picture_as_pdf),label:const Text('Reprint A4')),
            IconButton(tooltip:'Delete invoice',onPressed:()=>deleteInvoice(d.id),icon:const Icon(Icons.delete_outline,color:Colors.red)),
          ]),
        ])));
      });
    },
  );

  Future<void> backup() async {
    setState(()=>busy=true);
    try {
      final customersSnap=await FirebaseFirestore.instance.collection('customers').get();
      final invoicesSnap=await FirebaseFirestore.instance.collection('invoices').get();
      final productsSnap=await FirebaseFirestore.instance.collection('products').get();
      final data=jsonEncode({
        'exportedAt':DateTime.now().toIso8601String(),
        'customers':customersSnap.docs.map((d)=>{'id':d.id,...d.data()}).toList(),
        'products':productsSnap.docs.map((d)=>{'id':d.id,...d.data()}).toList(),
        'invoices':invoicesSnap.docs.map((d)=>{'id':d.id,...d.data()}).toList(),
      }, toEncodable:(o)=>o is Timestamp ? o.toDate().toIso8601String() : o.toString());
      await Share.share(data, subject:'FNS TRADERS backup JSON');
    } catch(e) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Backup error: $e')));
    } finally { if(mounted) setState(()=>busy=false); }
  }

  Widget productsTab() => Column(children: [
    Padding(
      padding: const EdgeInsets.all(10),
      child: TextField(
        onChanged: (v) => setState(() => search = v),
        decoration: const InputDecoration(
          hintText: 'Search product...',
          prefixIcon: Icon(Icons.search),
          border: OutlineInputBorder(),
        ),
      ),
    ),
    SizedBox(height:48,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:10),children:['All',...productCategories].map((category)=>Padding(padding:const EdgeInsets.only(right:6),child:ChoiceChip(label:Text(category),selected:selectedProductCategory==category,onSelected:(_)=>setState(()=>selectedProductCategory=category)))).toList())),
    Expanded(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('products').orderBy('name').snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Products load error: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snap.data!.docs.where((d) =>
            (d.data()['name'] ?? '').toString().toLowerCase().contains(search.toLowerCase()) &&
            (selectedProductCategory == 'All' || (d.data()['category'] ?? 'Other').toString() == selectedProductCategory)).toList();
          if (docs.isEmpty) return const Center(child: Text('Abhi products nahi hain. + button se add karein.'));
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (c, i) {
              final d = docs[i];
              final p = d.data();
              final url = (p['imageUrl'] ?? '').toString();
              return Card(
                child: ListTile(
                  leading: url.isEmpty
                    ? const CircleAvatar(child: Icon(Icons.inventory_2))
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(url, width: 55, height: 55, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image)),
                      ),
                  title: Text((p['name'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${p['category'] ?? 'Other Items'} | Retail: Rs. ${p['retailPrice'] ?? p['price'] ?? 0} | TP: ${p['purchaseTpPercent'] ?? 0}% (Rs. ${p['purchaseTpAmount'] ?? 0}) | Discount: ${p['purchaseDiscountPercent'] ?? 0}% (Rs. ${p['purchaseDiscountAmount'] ?? 0}) | Total discount: Rs. ${(((p['purchaseTpAmount'] ?? 0) as num).toDouble()+((p['purchaseDiscountAmount'] ?? 0) as num).toDouble()).toStringAsFixed(2)} | Net purchase: Rs. ${p['purchaseRate'] ?? 0} | Stock: ${p['stock'] ?? 0}'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Add to bill',
                      icon: const Icon(Icons.add_shopping_cart, color: Colors.green),
                      onPressed: () => setState(() => cart.update(
                        d.id,
                        (v) => {...v, 'qty': (v['qty'] as int) + 1},
                        ifAbsent: () => {'name': p['name'] ?? '', 'price': ((p['netRate'] ?? p['price']) as num?)?.toInt() ?? 0, 'retailPrice': ((p['purchaseRetailPrice'] ?? p['retailPrice'] ?? p['price']) as num?)?.toInt() ?? 0, 'purchaseRate': ((p['purchaseRate'] ?? 0) as num).toInt(), 'purchaseTpAmount': ((p['purchaseTpAmount'] ?? p['tpAmount'] ?? 0) as num).toInt(), 'qty': 1},
                      )),
                    ),
                    IconButton(
                      tooltip: 'Edit',
                      icon: const Icon(Icons.edit, color: Colors.blue),
                      onPressed: () => productForm(id: d.id, data: p),
                    ),
                    IconButton(
                      tooltip: 'Delete product',
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () => deleteProduct(d.id, p),
                    ),
                  ]),
                ),
              );
            },
          );
        },
      ),
    ),
  ]);

  Widget field(TextEditingController c,String label,{TextInputType? type})=>Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:c,keyboardType:type,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())));
  Widget billingTab()=>ListView(padding:const EdgeInsets.all(12),children:[
    const Text('NEW BILL / INVOICE',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
    field(customer,'Customer name'),field(phone,'Phone',type:TextInputType.phone),field(address,'Address'),
    const Divider(),if(cart.isEmpty)const Text('Products tab se items add karein.'),
    ...cart.entries.map((e){
      final rate=e.value['price'] as int;
      final qty=e.value['qty'] as int;
      final itemDiscount=((e.value['itemDiscount'] ?? 0) as num).toInt();
      final lineTotal=(rate-itemDiscount)*qty;
      return Card(
        child:Padding(
          padding:const EdgeInsets.all(10),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(e.value['name'].toString(),style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
            Text('Rate: Rs. $rate  ×  Qty: $qty'),
            Text('Item discount: Rs. $itemDiscount each  |  Amount: Rs. $lineTotal',
              style:const TextStyle(fontWeight:FontWeight.w600)),
            const SizedBox(height:6),
            Row(children:[
              Expanded(child:TextFormField(
                key:ValueKey('item-discount-${e.key}'),
                initialValue:itemDiscount.toString(),
                keyboardType:const TextInputType.numberWithOptions(decimal:false),
                decoration:const InputDecoration(labelText:'Item / Bracket Discount (Rs. each)',border:OutlineInputBorder(),isDense:true),
                onChanged:(v){
                  final value=int.tryParse(v.trim());
                  setState(()=>e.value['itemDiscount']=(value==null||value<0?0:value.clamp(0,rate)));
                },
              )),
              IconButton(tooltip:'Decrease quantity',onPressed:()=>setState(()=>e.value['qty']=qty>1?qty-1:1),icon:const Icon(Icons.remove_circle_outline)),
              Text('$qty'),
              IconButton(tooltip:'Increase quantity',onPressed:()=>setState(()=>e.value['qty']=qty+1),icon:const Icon(Icons.add_circle_outline)),
              IconButton(tooltip:'Remove item',onPressed:()=>setState(()=>cart.remove(e.key)),icon:const Icon(Icons.delete_outline,color:Colors.red)),
            ]),
          ]),
        ),
      );
    }),
    TextField(controller:discount,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Additional bill discount (Rs.)',border:OutlineInputBorder()),onChanged:(_)=>setState((){})),
    
    TextField(controller:advanceTaxPercent,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Advance Tax (%)',border:OutlineInputBorder()),onChanged:(_)=>setState((){})),
    
    Text('Net Amount: Rs. $finalTotal',style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold,color:Colors.red)),
    const SizedBox(height:12),FilledButton.icon(onPressed:busy?null:()=>checkout(false),icon:const Icon(Icons.print),label:Text(busy?'Please wait...':'Save & Print A4')),
    OutlinedButton.icon(onPressed:busy?null:()=>checkout(true),icon:const Icon(Icons.receipt_long),label:const Text('Save & Print Thermal 80mm')),
    const SizedBox(height:16),
    const Divider(),
    const Text('THERMAL PREVIEW / PDF DOWNLOAD',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
    const Text('Latest saved bill ke liye preview aur PDF download yahan se karein.'),
    StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
      stream:FirebaseFirestore.instance.collection('invoices').orderBy('createdAt',descending:true).limit(50).snapshots(),
      builder:(context,snap){
        if(snap.hasError)return Text('Invoice load error: ${snap.error}');
        if(!snap.hasData)return const Padding(padding:EdgeInsets.all(8),child:LinearProgressIndicator());
        final docs=snap.data!.docs.where((d)=>d.data()['recordType']!='ledgerPayment').toList();
        if(docs.isEmpty)return const Text('Pehle bill save karein; phir yahan thermal options nazar aayenge.');
        final latest=docs.first.data();
        return Wrap(spacing:8,runSpacing:8,children:[
          OutlinedButton.icon(
            onPressed:busy?null:()=>reprintInvoice(latest,thermal:true,previewOnly:true),
            icon:const Icon(Icons.preview),label:const Text('Preview 80mm')),
          OutlinedButton.icon(
            onPressed:busy?null:()=>reprintInvoice(latest,thermal:true,downloadOnly:true),
            icon:const Icon(Icons.download),label:const Text('Download 80mm PDF')),
        ]);
      },
    ),
  ]);

  Future<void> printCustomerOrderThermal({
    required String orderId,
    required Map<String, dynamic> order,
    required Map<String, dynamic> customerData,
  }) async {
    final settingsSnap = await FirebaseFirestore.instance.collection('app_settings').doc('business').get();
    final settings = settingsSnap.data() ?? <String,dynamic>{};
    final rawDate = order['createdAt'];
    final orderDate = rawDate is Timestamp ? rawDate.toDate() : DateTime.now();
    final rawItems = (order['items'] as List?) ?? [];
    final items = <Map<String,dynamic>>[];
    var itemDiscountTotal = 0;
    var calculatedSubtotal = 0;
    for (final raw in rawItems) {
      final m = Map<String,dynamic>.from(raw as Map);
      final qty = (m['quantity'] ?? m['qty'] ?? 0) as num;
      final rate = (m['price'] ?? m['rate'] ?? 0) as num;
      final discount = (m['discountRate'] ?? m['itemDiscount'] ?? m['discount'] ?? 0) as num;
      final amount = (m['amount'] ?? qty * (rate - discount)) as num;
      itemDiscountTotal += (discount * qty).toInt();
      calculatedSubtotal += (rate * qty).toInt();
      items.add({'name': (m['name'] ?? 'Product').toString(), 'qty': qty.toInt(), 'price': rate.toInt(), 'itemDiscount': discount.toInt(), 'amount': amount.toInt()});
    }
    final total = ((order['total'] ?? 0) as num).toInt();
    final paid = ((order['paidAmount'] ?? 0) as num).toInt();
    final billDiscount = ((order['discount'] ?? 0) as num).toInt();
    final shopName = (customerData['shopName'] ?? order['customerName'] ?? order['customerEmail'] ?? 'Customer').toString();
    final customerPhone = (customerData['contact'] ?? order['customerPhone'] ?? '').toString();
    final customerAddress = (customerData['address'] ?? order['customerAddress'] ?? '').toString();
    final orderNo = formatFNSOrderNumber(order['orderNo'] ?? orderId);
    final ok = await _printThermalDirect(
      businessName: (settings['businessName'] ?? 'FNS TRADERS').toString(),
      legalName: (settings['legalName'] ?? 'BABA FALAK NAZ & SONS TRADERS').toString(),
      businessAddress: (settings['address'] ?? 'Plot No. A-46, Sector 8/A, Bilal Colony, K.I.A Karachi').toString(),
      businessPhone: (settings['phone'] ?? '0334-3738405').toString(),
      invoiceNo: 'ORDER $orderNo',
      date: orderDate,
      items: items,
      billSubtotal: ((order['subtotal'] ?? calculatedSubtotal) as num).toInt(),
      itemDiscounts: itemDiscountTotal,
      billDiscount: billDiscount,
      total: total,
      paid: paid,
      logoUrl: (settings['logoUrl'] ?? '').toString(),
      customerName: shopName,
      customerPhone: customerPhone,
      customerAddress: customerAddress,
    );
    if (mounted && ok) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Customer order ka thermal bill print ho gaya.')));
  }

  Future<void> printCustomerOrder({
    required String orderId,
    required Map<String, dynamic> order,
    required Map<String, dynamic> customerData,
  }) async {
    final items = (order['items'] as List?) ?? [];
    final now = DateTime.now();
    final businessSnap = await FirebaseFirestore.instance.collection('app_settings').doc('business').get();
    final business = businessSnap.data() ?? <String,dynamic>{};
    final businessName = (business['businessName'] ?? 'FNS TRADERS').toString();
    final legalName = (business['legalName'] ?? 'BABA FALAK NAZ & SONS TRADERS').toString();
    final businessAddress = (business['address'] ?? 'Plot No. A-46, Sector 8/A, Bilal Colony, K.I.A Karachi').toString();
    final businessPhone = (business['phone'] ?? '0334-3738405').toString();
    final tagline = (business['tagline'] ?? 'We Believe in Truth in Business').toString();
    final expiryNote = (business['expiryNote'] ?? 'Please check product expiry dates at the time of delivery.').toString();
    final footerNote = (business['footerNote'] ?? 'Please keep this bill for your records and any expiry-related claim.').toString();
    Uint8List? logoBytes;
    try { logoBytes = (await rootBundle.load('fns_logo.webp')).buffer.asUint8List(); } catch (_) {}
    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: [
        if (logoBytes != null && logoBytes.isNotEmpty)
          pw.Positioned(
            left: 0, right: 0, top: 0, bottom: 0,
            child: pw.Center(
              child: pw.Transform.rotate(
                angle: 0.52,
                child: pw.Opacity(
                  opacity: 0.18,
                  child: pw.Image(pw.MemoryImage(logoBytes), width: 350, fit: pw.BoxFit.contain),
                ),
              ),
            ),
          ),
        pw.Align(
          alignment: pw.Alignment.topLeft,
          child: pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(24, 18, 24, 24),
            child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (logoBytes != null) pw.Center(child: pw.Image(pw.MemoryImage(logoBytes), height: 75, fit: pw.BoxFit.contain)),
          pw.Center(child: pw.Text(businessName, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14))),
          pw.Center(child: pw.Text(businessAddress)),
          pw.Center(child: pw.Text('Phone: $businessPhone')),
          pw.Divider(),
          pw.Text('ORDER BILL', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          pw.Text('Order No: ${formatFNSOrderNumber(order['orderNo'] ?? orderId)}'),
          pw.Text('Date: ${now.toString().substring(0, 16)}'),
          pw.Text('Customer / Shop: ${customerData['shopName'] ?? 'Customer'}'),
          pw.Text('Mobile: ${customerData['contact'] ?? ''}'),
          pw.Text('Address: ${customerData['address'] ?? ''}'),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: ['Product', 'Qty', 'Rate', 'Discount', 'Amount'],
            data: [
              for (int i = 0; i < items.length; i++)
                () {
                  final m = Map<String, dynamic>.from(items[i] as Map);
                  final qty = (m['quantity'] ?? m['qty'] ?? 0) as num;
                  final price = (m['price'] ?? m['rate'] ?? 0) as num;
                  final discount = (m['discountRate'] ?? m['itemDiscount'] ?? 0) as num;
                  final amount = (m['amount'] ?? (qty * (price - discount))) as num;
                  return [cleanFNSInvoiceItemName(m['name'] ?? 'Product'), '${qty}', 'Rs. ${price}', 'Rs. ${discount}', 'Rs. ${amount}'];
                }(),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Container(padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8), decoration: pw.BoxDecoration(border: pw.Border.all(width: 1), borderRadius: pw.BorderRadius.circular(5)), child: pw.Text('GRAND TOTAL: Rs. ${order['total'] ?? 0}', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold))),
          ),
          pw.SizedBox(height: 24),
          pw.Center(child: pw.Text(expiryNote, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9))),
          pw.Center(child: pw.Text(footerNote, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9))),
          pw.SizedBox(height: 5),
          pw.Center(child: pw.Text(tagline, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold))),
          pw.Center(child: pw.Text('Thank you for your order!', textAlign: pw.TextAlign.center)),
        ],
            ),
          ),
        ),
      ])));
    await Printing.layoutPdf(onLayout: (_) async => pdf.save());
  }

  Widget ordersTab() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('orders')
        .orderBy('createdAt', descending: true)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Orders load nahi huay. Firestore Rules check karein.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final allDocs = snapshot.data!.docs;
      final statuses = ['Pending', 'Confirmed', 'Cancelled'];
      final selectedStatus = statuses[orderStatusTab];
      final docs = allDocs.where((doc) =>
        (doc.data()['status'] ?? 'Pending').toString() == selectedStatus
      ).toList();
      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
          child: Row(children: List.generate(statuses.length, (i) {
            final count = allDocs.where((doc) =>
              (doc.data()['status'] ?? 'Pending').toString() == statuses[i]
            ).length;
            return Expanded(child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: FilledButton.tonal(
                onPressed: () => setState(() => orderStatusTab = i),
                style: FilledButton.styleFrom(
                  backgroundColor: orderStatusTab == i ? Colors.green.shade700 : Colors.grey.shade200,
                  foregroundColor: orderStatusTab == i ? Colors.white : Colors.black87,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                ),
                child: FittedBox(fit: BoxFit.scaleDown,
                  child: Text('${statuses[i]} (${count})', style: const TextStyle(fontWeight: FontWeight.bold))),
              ),
            ));
          })),
        ),
        Expanded(child: docs.isEmpty
          ? Center(child: Text('Abhi koi ${selectedStatus.toLowerCase()} order nahi hai.'))
          : ListView.builder(
        padding: const EdgeInsets.all(10),
        itemCount: docs.length,
        itemBuilder: (context, index) {
          final doc = docs[index];
          final data = doc.data();
          final items = (data['items'] as List?) ?? [];
          final itemLines = items.map((item) {
            final m = Map<String, dynamic>.from(item as Map);
            return '${m['name'] ?? 'Product'} × ${m['quantity'] ?? m['qty'] ?? 0}';
          }).join('\n');
          final customerId = (data['customerId'] ?? '').toString();
          final status = (data['status'] ?? 'Pending').toString();
          final paidController = TextEditingController(text: ((data['paidAmount'] ?? 0) as num).toString());
          return Card(
            child: ListTile(
              onTap: () async {
                Map<String, dynamic> customerData = {};
                if (customerId.isNotEmpty) {
                  try {
                    final profile = await FirebaseFirestore.instance.collection('customers').doc(customerId).get();
                    customerData = profile.data() ?? {};
                  } catch (_) {}
                }
                if (!context.mounted) return;
                await showDialog<void>(
                  context: context,
                  builder: (dialogContext) => StatefulBuilder(
                    builder: (dialogContext, setDialogState) => AlertDialog(
                      title: Text('Order ${formatFNSOrderNumber(data['orderNo'] ?? doc.id)}'),
                      content: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Customer / Shop: ${customerData['shopName'] ?? data['customerName'] ?? 'Customer'}'),
                            Text('Mobile: ${customerData['contact'] ?? data['customerPhone'] ?? ''}'),
                            Text('Address: ${customerData['address'] ?? data['customerAddress'] ?? ''}'),
                            const SizedBox(height: 8),
                            Text('Status: ${data['status'] ?? 'Pending'}'),
                            Text('Total: Rs. ${data['total'] ?? 0}'),
                            Text('Payment: ${data['paymentStatus'] ?? 'Unpaid'}'),
                            Text('Paid: Rs. ${data['paidAmount'] ?? 0}'),
                            Text('Balance: Rs. ${data['balance'] ?? data['total'] ?? 0}'),
                            const SizedBox(height: 10),
                            TextField(controller: paidController, keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Payment received (Rs.)', border: OutlineInputBorder())),
                            const SizedBox(height: 6),
                            Wrap(spacing: 8, children: [
                              FilledButton(onPressed: () async {
                                final total = ((data['total'] ?? 0) as num).toInt();
                                final paid = (int.tryParse(paidController.text.trim()) ?? 0).clamp(0, total);
                                final balance = total - paid;
                                final paymentStatus = balance == 0 ? 'Paid' : paid > 0 ? 'Partial Paid' : 'Unpaid';
                                try {
                                  await doc.reference.update({'paidAmount': paid, 'balance': balance, 'paymentStatus': paymentStatus, 'paymentUpdatedAt': FieldValue.serverTimestamp()});
                                  data['paidAmount'] = paid; data['balance'] = balance; data['paymentStatus'] = paymentStatus;
                                  setDialogState(() {});
                                } catch (e) {
                                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Payment save nahi hui: $e')));
                                }
                              }, child: const Text('Save Payment')),
                              OutlinedButton(onPressed: () async {
                                final total = ((data['total'] ?? 0) as num).toInt();
                                try {
                                  await doc.reference.update({'paidAmount': total, 'balance': 0, 'paymentStatus': 'Paid', 'paymentUpdatedAt': FieldValue.serverTimestamp()});
                                  data['paidAmount'] = total; data['balance'] = 0; data['paymentStatus'] = 'Paid';
                                  paidController.text = total.toString(); setDialogState(() {});
                                } catch (e) {
                                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Paid status save nahi hua: $e')));
                                }
                              }, child: const Text('Mark Paid')),
                            ]),
                            const SizedBox(height: 12),
                            const Text('Items', style: TextStyle(fontWeight: FontWeight.bold)),
                            Text(itemLines.isEmpty ? 'No item details found' : itemLines),
                          ],
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Close'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              await printCustomerOrderThermal(orderId: doc.id, order: data, customerData: customerData);
                            } catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Thermal print error: $e')));
                            }
                          },
                          icon: const Icon(Icons.print),
                          label: const Text('Print 80mm Bluetooth'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              await printCustomerOrder(orderId: doc.id, order: data, customerData: customerData);
                            } catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('A4 print error: $e')));
                            }
                          },
                          icon: const Icon(Icons.picture_as_pdf),
                          label: const Text('Print A4 Wi-Fi'),
                        ),
                        OutlinedButton.icon(
                          onPressed: ['Cancelled', 'Delivered'].contains(data['status']) ? null : () async {
                            final yes = await showDialog<bool>(
                              context: dialogContext,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Cancel Order?'),
                                content: Text('Order ${formatFNSOrderNumber(data['orderNo'] ?? doc.id)} cancel karna hai?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
                                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, Cancel')),
                                ],
                              ),
                            );
                            if (yes != true) return;
                            try {
                              await doc.reference.update({
                                'status': 'Cancelled',
                                'cancelledAt': FieldValue.serverTimestamp(),
                                'cancelledBy': 'admin',
                              });
                              data['status'] = 'Cancelled';
                              setDialogState(() {});
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Order Cancelled')),
                              );
                            } catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Cancel nahi hua: $e')),
                              );
                            }
                          },
                          icon: const Icon(Icons.cancel_outlined, color: Colors.red),
                          label: const Text('Cancel Order'),
                        ),
                        FilledButton.icon(
                          onPressed: (data['status'] ?? 'Pending') == 'Confirmed' ? null : () async {
                            try {
                              await doc.reference.update({'status': 'Confirmed', 'confirmedAt': FieldValue.serverTimestamp()});
                              data['status'] = 'Confirmed';
                              setDialogState(() {});
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Order Confirmed')));
                            } catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Confirm nahi hua: $e')));
                            }
                          },
                          icon: const Icon(Icons.check_circle),
                          label: const Text('Confirm Order'),
                        ),
                      ],
                    ),
                  ),
                );
              },
              leading: Icon(status == 'Confirmed' ? Icons.check_circle : Icons.shopping_bag, color: status == 'Confirmed' ? Colors.green : Colors.orange),
              title: Text('Order ${formatFNSOrderNumber(data['orderNo'] ?? doc.id)}'),
              subtitle: Text(
                '${data['customerName'] ?? data['customerEmail'] ?? 'Customer'}\n'
                '$status\n'
                '$itemLines',
              ),
              isThreeLine: true,
              trailing: Text('Rs. ${data['total'] ?? 0}'),
            ),
          );
        },
      )),
      ]);
    },
  );


  Future<void> inventoryEntry(String type) async {
    final itemCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final bonusQtyCtrl = TextEditingController(text: '0');
    final rateCtrl = TextEditingController(text: '0');
    final retailCtrl = TextEditingController(text: '0');
    final tpPercentCtrl = TextEditingController(text: '15');
    final netPurchaseRateCtrl = TextEditingController();
    bool netRateMode = false;
    final discountPercentCtrl = TextEditingController(text: '0');
    final purchaseTaxPercentCtrl = TextEditingController(text: '0');
    final partyCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String? productId;
    String? productName;
    bool saving = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(type == 'purchase' ? 'Record Purchase' : type == 'sale' ? 'Record Sale' : 'Record Expense'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (type != 'expense')
              StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
                stream: FirebaseFirestore.instance.collection('products').orderBy('name').snapshots(),
                builder: (c, snap) {
                  final docs = snap.data?.docs ?? [];
                  return DropdownButtonFormField<String>(
                    value: productId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Item'),
                    items: docs.map((d) => DropdownMenuItem<String>(value: d.id, child: Text('${d.data()['name'] ?? 'Item'}'))).toList(),
                    onChanged: saving ? null : (v) {
                      if (v == null) return;
                      final d = docs.firstWhere((x) => x.id == v);
                      setD(() {
                        productId = v;
                        productName = (d.data()['name'] ?? 'Item').toString();
                        final currentRate = type == 'sale' ? (d.data()['netRate'] ?? d.data()['price']) : d.data()['purchaseRate'];
                        rateCtrl.text = (currentRate ?? 0).toString();
                        if (type == 'purchase') { retailCtrl.text = ((d.data()['price'] ?? 0) as num).toString(); netPurchaseRateCtrl.clear(); netRateMode = false; }
                      });
                    },
                  );
                },
              ),
            if (type == 'purchase' || type == 'expense')
              TextField(controller: partyCtrl, decoration: InputDecoration(labelText: type == 'purchase' ? 'Supplier name' : 'Expense type / details')),
            if (type != 'expense') TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: type == 'purchase' ? 'Purchase Quantity (paid)' : 'Quantity', helperText: type == 'purchase' ? 'Example: 10 paid + 2 free' : null), onChanged: (_) => setD(() {})),
            if (type == 'purchase') TextField(controller: bonusQtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Bonus Quantity (free) — e.g. 10 + 2 mein 2'), onChanged: (_) => setD(() {})),
            if (type == 'purchase') Builder(builder: (_) { final paid = int.tryParse(qtyCtrl.text.trim()) ?? 0; final bonus = int.tryParse(bonusQtyCtrl.text.trim()) ?? 0; return Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: Align(alignment: Alignment.centerLeft, child: Text('Stock mein add hoga: $paid + $bonus = ${paid + bonus} total quantity', style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.green)))); }),
            if (type == 'purchase') ...[
              TextField(controller: retailCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Retail Price (Rs.)'), onChanged: (_) => setD(() {})),
              TextField(controller: tpPercentCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'TP (%)'), onChanged: (_) { netRateMode = false; netPurchaseRateCtrl.clear(); setD(() {}); }),
              TextField(controller: netPurchaseRateCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Net Rate (Rs.) — enter to auto-calculate TP %'), onChanged: (v) { final retail = double.tryParse(retailCtrl.text) ?? 0; final disc = (double.tryParse(discountPercentCtrl.text) ?? 0).clamp(0,100); final target = double.tryParse(v); if (retail > 0 && target != null) { final factor = 1 - disc / 100; tpPercentCtrl.text = factor > 0 ? (((retail - target / factor) / retail) * 100).clamp(0,100).toStringAsFixed(2) : '0'; netRateMode = true; } setD(() {}); }),
              Builder(builder: (_) { final retail = double.tryParse(retailCtrl.text) ?? 0; final pct = (double.tryParse(tpPercentCtrl.text) ?? 0).clamp(0,100); return Text('TP deduction: Rs. ${(retail*pct/100).toStringAsFixed(2)}'); }),
              TextField(controller: discountPercentCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Extra Discount (%)'), onChanged: (_) => setD(() {})),
              TextField(controller: purchaseTaxPercentCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Advance Tax (%)', helperText: 'Decimal allowed: 0.25, 0.5, 0.75, etc.'), onChanged: (_) => setD(() {})),
              Builder(builder: (_) { final retail = double.tryParse(retailCtrl.text) ?? 0; final tp = (double.tryParse(tpPercentCtrl.text) ?? 0).clamp(0,100); final disc = (double.tryParse(discountPercentCtrl.text) ?? 0).clamp(0,100); final afterTp = retail*(1-tp/100); final discAmount = afterTp*disc/100; return Text('Extra discount: Rs. ${discAmount.toStringAsFixed(2)}  |  Net purchase rate: Rs. ${(afterTp-discAmount).toStringAsFixed(2)}',style:const TextStyle(fontWeight:FontWeight.bold)); }),
            ] else
              TextField(controller: rateCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: type == 'expense' ? 'Expense amount (Rs.)' : 'Sale rate per item (Rs.)')),
            TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Notes (optional)')),
          ])),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: saving ? null : () async {
                final qty = int.tryParse(qtyCtrl.text.trim());
                final bonusQty = type == 'purchase' ? (int.tryParse(bonusQtyCtrl.text.trim()) ?? 0) : 0;
                final tpPct = (double.tryParse(tpPercentCtrl.text.trim()) ?? 0).clamp(0,100).toDouble();
                final discountPct = (double.tryParse(discountPercentCtrl.text.trim()) ?? 0).clamp(0,100).toDouble();
                final retailPrice = double.tryParse(retailCtrl.text.trim()) ?? 0;
                final tpAmount = retailPrice * tpPct / 100;
                final afterTp = retailPrice - tpAmount;
                final discountAmount = afterTp * discountPct / 100;
                final purchaseTaxPct = (double.tryParse(purchaseTaxPercentCtrl.text.trim()) ?? 0).clamp(0,100).toDouble();
                final purchaseTaxAmount = (afterTp - discountAmount) * purchaseTaxPct / 100;
                final enteredNetRate = double.tryParse(netPurchaseRateCtrl.text.trim());
                final calculatedNetBeforeTax = type == 'purchase' && netRateMode && enteredNetRate != null ? enteredNetRate : afterTp - discountAmount;
                final totalPaidUnitCost = calculatedNetBeforeTax + calculatedNetBeforeTax * purchaseTaxPct / 100;
                final receivedQty = (qty ?? 0) + bonusQty;
                final rate = type == 'purchase' ? (receivedQty > 0 ? totalPaidUnitCost * (qty ?? 0) / receivedQty : totalPaidUnitCost) : double.tryParse(rateCtrl.text.trim());
                if (rate == null || rate < 0 || (type == 'purchase' && (retailPrice <= 0 || bonusQty < 0)) || (type != 'expense' && (productId == null || qty == null || qty <= 0)) || (type == 'expense' && partyCtrl.text.trim().isEmpty)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Item, valid quantity/rate aur required details check karein.')));
                  return;
                }
                setD(() => saving = true);
                try {
                  final db = FirebaseFirestore.instance;
                  if (type == 'expense') {
                    await db.collection('expenses').add({'description':partyCtrl.text.trim(),'amount':rate,'notes':noteCtrl.text.trim(),'createdAt':FieldValue.serverTimestamp()});
                  } else {
                    final ref = db.collection('products').doc(productId);
                    await db.runTransaction((tx) async {
                      final snap = await tx.get(ref);
                      if (!snap.exists) throw Exception('Item not found');
                      final data = snap.data()!;
                      final stock = ((data['stock'] ?? 0) as num).toInt();
                      if (type == 'sale' && stock < qty!) throw Exception('Stock kam hai. Available: $stock');
                      final newStock = type == 'purchase' ? stock + qty! + bonusQty : stock - qty!;
                      final update = <String,dynamic>{'stock':newStock,'updatedAt':FieldValue.serverTimestamp()};
                      if (type == 'purchase') {
                        update['purchaseRate'] = rate;
                        update['purchaseRetailPrice'] = retailPrice;
                        update['purchaseTpPercent'] = tpPct;
                        update['purchaseTpAmount'] = tpAmount;
                        update['purchaseDiscountPercent'] = discountPct;
                        update['purchaseDiscountAmount'] = discountAmount;
                        update['purchaseAdvanceTaxPercent'] = purchaseTaxPct;
                        update['purchaseAdvanceTaxAmount'] = purchaseTaxAmount;
                      }
                      tx.update(ref, update);
                      tx.set(db.collection(type == 'purchase' ? 'purchases' : 'sales').doc(), {
                        'productId':productId,'productName':data['name'] ?? productName ?? 'Item',
                        'quantity':qty,'bonusQuantity':bonusQty,'receivedQuantity':type == 'purchase' ? qty! + bonusQty : qty,'rate':rate,'amount':type == 'purchase' ? totalPaidUnitCost * qty! : qty! * rate,
                        if (type == 'purchase') 'retailPrice':retailPrice,
                        if (type == 'purchase') 'tpPercent':tpPct,
                        if (type == 'purchase') 'tpAmount':tpAmount,
                        if (type == 'purchase') 'discountPercent':discountPct,
                        if (type == 'purchase') 'discountAmount':discountAmount,
                        if (type == 'purchase') 'advanceTaxPercent':purchaseTaxPct,
                        if (type == 'purchase') 'bonusQuantity':bonusQty,
                        if (type == 'purchase') 'receivedQuantity':qty! + bonusQty,
                        if (type == 'purchase') 'advanceTaxAmount':purchaseTaxAmount,
                        'supplier':type == 'purchase' ? partyCtrl.text.trim() : '',
                        'notes':noteCtrl.text.trim(),'createdAt':FieldValue.serverTimestamp(),
                        if (type == 'sale') 'costRate':(data['purchaseRate'] ?? 0),
                        if (type == 'sale') 'profit':(rate - ((data['purchaseRate'] ?? 0) as num).toDouble()) * qty,
                      });
                    });
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(type == 'purchase' ? 'Purchase saved; stock increased.' : type == 'sale' ? 'Sale saved; stock decreased.' : 'Expense saved.')));
                } catch (e) {
                  setD(() => saving = false);
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save nahi hua: $e')));
                }
              },
              child: saving ? const SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2)) : const Text('Save Record'),
            ),
          ],
        ),
      ),
    );
    itemCtrl.dispose(); qtyCtrl.dispose(); bonusQtyCtrl.dispose(); rateCtrl.dispose(); retailCtrl.dispose(); tpPercentCtrl.dispose(); netPurchaseRateCtrl.dispose(); discountPercentCtrl.dispose(); purchaseTaxPercentCtrl.dispose(); partyCtrl.dispose(); noteCtrl.dispose();
  }

  Widget inventoryTab() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      const Text('INVENTORY & PROFIT / LOSS', style: TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
      const SizedBox(height:8),
      const Text('Purchase se stock barhega, sale se stock kam hoga. Sale profit purchase rate ke mutabiq estimate hoga.'),
      const SizedBox(height:12),
      Wrap(spacing:8, runSpacing:8, children:[
        FilledButton.icon(onPressed:()=>inventoryEntry('purchase'), icon:const Icon(Icons.add_box), label:const Text('Purchase')),
        FilledButton.icon(onPressed:()=>inventoryEntry('sale'), icon:const Icon(Icons.point_of_sale), label:const Text('Sale')),
        OutlinedButton.icon(onPressed:()=>inventoryEntry('expense'), icon:const Icon(Icons.money_off), label:const Text('Expense')),
      ]),
      const SizedBox(height:12),
      StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
        stream: FirebaseFirestore.instance.collection('products').snapshots(),
        builder:(context,snap){
          final docs=snap.data?.docs ?? [];
          final stockValue=docs.fold<double>(0,(sum,d)=>sum+(((d.data()['stock'] ?? 0) as num).toDouble()*((d.data()['purchaseRate'] ?? 0) as num).toDouble()));
          final low=docs.where((d)=>((d.data()['stock'] ?? 0) as num)<=5).length;
          return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Current Inventory',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
            Text('Items: ${docs.length}'),
            Text('Estimated stock cost: Rs. ${stockValue.toStringAsFixed(2)}'),
            Text('Low stock (5 or less): $low'),
          ])));
        },
      ),
      StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
        stream: FirebaseFirestore.instance.collection('sales').snapshots(),
        builder:(context,salesSnap)=>StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
          stream: FirebaseFirestore.instance.collection('expenses').snapshots(),
          builder:(context,expenseSnap){
            final sales=salesSnap.data?.docs ?? [];
            final expenses=expenseSnap.data?.docs ?? [];
            final revenue=sales.fold<double>(0,(sum,d)=>sum+((d.data()['amount'] ?? 0) as num).toDouble());
            final gross=sales.fold<double>(0,(sum,d)=>sum+((d.data()['profit'] ?? 0) as num).toDouble());
            final expenseTotal=expenses.fold<double>(0,(sum,d)=>sum+((d.data()['amount'] ?? 0) as num).toDouble());
            return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text('All-time Summary',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
              Text('Recorded sales: Rs. ${revenue.toStringAsFixed(2)}'),
              Text('Estimated gross profit: Rs. ${gross.toStringAsFixed(2)}'),
              Text('Expenses: Rs. ${expenseTotal.toStringAsFixed(2)}'),
              Text('Estimated net profit/loss: Rs. ${(gross-expenseTotal).toStringAsFixed(2)}',style:TextStyle(fontWeight:FontWeight.bold,color:gross-expenseTotal>=0?Colors.green:Colors.red)),
              const Text('Note: Existing billing sales tab ke sales is report mein tab tak shamil nahi jab tak unka inventory sales record na banaya jaye.',style:TextStyle(fontSize:11)),

              const SizedBox(height: 12),
              const Text('Recorded Inventory Sales',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
              StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
                stream:FirebaseFirestore.instance.collection('sales').orderBy('createdAt',descending:true).snapshots(),
                builder:(context,listSnap){
                  if(!listSnap.hasData)return const Padding(padding:EdgeInsets.all(10),child:CircularProgressIndicator());
                  final records=listSnap.data!.docs;
                  if(records.isEmpty)return const Text('No manual sales recorded.');
                  return Column(children:records.map((saleDoc){
                    final sale=saleDoc.data();final stamp=sale['createdAt'];
                    final date=stamp is Timestamp?stamp.toDate().toString().substring(0,16):'';
                    return ListTile(
                      contentPadding:EdgeInsets.zero,
                      title:Text((sale['productName'] ?? 'Item').toString()),
                      subtitle:Text('Qty: ${sale['quantity'] ?? 0} | Rate: Rs. ${sale['rate'] ?? 0} | $date'),
                      trailing:Row(mainAxisSize:MainAxisSize.min,children:[
                        Text('Rs. ${sale['amount'] ?? 0}'),
                        IconButton(tooltip:'Delete sale and restore stock',icon:const Icon(Icons.delete_outline,color:Colors.red),onPressed:() async {
                          final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
                            title:const Text('Delete this sale?'),
                            content:const Text('Sale record delete hoga aur sold quantity stock mein wapas add hogi.'),
                            actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))],
                          ));
                          if(yes!=true)return;
                          try {
                            await FirebaseFirestore.instance.runTransaction((tx) async {
                              final productId=(sale['productId'] ?? '').toString();
                              final productRef=FirebaseFirestore.instance.collection('products').doc(productId);
                              final productSnap=await tx.get(productRef);
                              if(productSnap.exists){
                                final stock=((productSnap.data()?['stock'] ?? 0) as num).toInt();
                                final qty=((sale['quantity'] ?? 0) as num).toInt();
                                tx.update(productRef,{'stock':stock+qty,'updatedAt':FieldValue.serverTimestamp()});
                              }
                              tx.delete(saleDoc.reference);
                            });
                            if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Sale deleted; stock restored.')));
                          } catch(e) {if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Sale delete error: $e')));}
                        }),
                      ]),
                    );
                  }).toList());
                },
              ),

            ])));
          },
        ),
      ),
    ],
  );

  Widget backupTab()=>Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Icon(Icons.cloud_done,size:60,color:Colors.green),
    const Text('Firebase cloud records',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    const Text('Products, customers aur invoices Firebase mein save honge. Manual backup JSON text ke taur par share kar sakte hain.'),
    const SizedBox(height:16),FilledButton.icon(onPressed:busy?null:backup,icon:const Icon(Icons.share),label:Text(busy?'Please wait...':'Export backup')),
    TextButton(onPressed:()=>FirebaseAuth.instance.signOut(),child:const Text('Log out')),
  ])));


  Future<void> editBusinessSettings(Map<String,dynamic> current) async {
    final nameCtrl = TextEditingController(text: (current['businessName'] ?? 'FNS TRADERS').toString());
    final legalCtrl = TextEditingController(text: (current['legalName'] ?? 'BABA FALAK NAZ & SONS TRADERS').toString());
    final addressCtrl = TextEditingController(text: (current['address'] ?? 'Plot No. A-46, Sector 8/A, Bilal Colony, K.I.A Karachi').toString());
    final phoneCtrl = TextEditingController(text: (current['phone'] ?? '0334-3738405').toString());
    final taglineCtrl = TextEditingController(text: (current['tagline'] ?? 'We Believe in Truth in Business').toString());
    final expiryCtrl = TextEditingController(text: (current['expiryNote'] ?? 'Please check product expiry dates at the time of delivery.').toString());
    final footerCtrl = TextEditingController(text: (current['footerNote'] ?? 'Please keep this bill for your records and any expiry-related claim.').toString());
    String? logoUrl = (current['logoUrl'] ?? '').toString().isEmpty ? null : current['logoUrl'].toString();
    Uint8List? logoBytes;
    bool saving = false;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx,setD)=>AlertDialog(
      title: const Text('Edit Business Settings'),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize:MainAxisSize.min,children:[
        if (logoBytes != null) Image.memory(logoBytes!,height:90,fit:BoxFit.contain) else if (logoUrl != null) Image.network(logoUrl!,height:90,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.store,size:60)) else const Icon(Icons.store,size:60),
        OutlinedButton.icon(onPressed:saving?null:() async { final picked=await ImagePicker().pickImage(source:ImageSource.gallery,imageQuality:100,maxWidth:2000); if(picked!=null){logoBytes=await picked.readAsBytes();setD((){});} },icon:const Icon(Icons.image),label:const Text('Change business logo')),
        Text('Apna logo lagayein; isi logo ko invoices aur thermal bills par print kiya jayega.',style:TextStyle(fontSize:12,color:Colors.black54)),
        TextField(controller:nameCtrl,decoration:const InputDecoration(labelText:'Business name')),
        TextField(controller:legalCtrl,decoration:const InputDecoration(labelText:'Registered / full business name')),
        TextField(controller:addressCtrl,maxLines:2,decoration:const InputDecoration(labelText:'Business address')),
        TextField(controller:phoneCtrl,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Contact number')),
        TextField(controller:taglineCtrl,decoration:const InputDecoration(labelText:'Bill tagline')),
        TextField(controller:expiryCtrl,maxLines:2,decoration:const InputDecoration(labelText:'Expiry reminder on bill')),
        TextField(controller:footerCtrl,maxLines:2,decoration:const InputDecoration(labelText:'Bill footer / return note')),
      ]))),
      actions:[
        TextButton(onPressed:saving?null:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:saving?null:() async {
          if(nameCtrl.text.trim().isEmpty || addressCtrl.text.trim().isEmpty || phoneCtrl.text.trim().isEmpty){
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Business name, address aur phone zaroor likhein.'))); return;
          }
          setD(()=>saving=true);
          try {
            if(logoBytes!=null){ final logoRef=FirebaseStorage.instance.ref('business_logos/${DateTime.now().millisecondsSinceEpoch}.png'); await logoRef.putData(logoBytes!,SettableMetadata(contentType:'image/png')); logoUrl=await logoRef.getDownloadURL(); }
            await FirebaseFirestore.instance.collection('app_settings').doc('business').set({
              'businessName':nameCtrl.text.trim(),'legalName':legalCtrl.text.trim(),'logoUrl':logoUrl ?? '',
              'address':addressCtrl.text.trim(),'phone':phoneCtrl.text.trim(),
              'tagline':taglineCtrl.text.trim(),'expiryNote':expiryCtrl.text.trim(),
              'footerNote':footerCtrl.text.trim(),'updatedAt':FieldValue.serverTimestamp(),
            },SetOptions(merge:true));
            if(ctx.mounted) Navigator.pop(ctx);
            if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Business settings save ho gayi hain.')));
          } catch(e) {
            setD(()=>saving=false);
            if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Settings save nahi hui: $e')));
          }
        },child:saving?const SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2)):const Text('Save Changes')),
      ],
    )));
    nameCtrl.dispose();legalCtrl.dispose();addressCtrl.dispose();phoneCtrl.dispose();taglineCtrl.dispose();expiryCtrl.dispose();footerCtrl.dispose();
  }

  Widget settingsTab()=>StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
    stream:FirebaseFirestore.instance.collection('app_settings').doc('business').snapshots(),
    builder:(context,snap){
      final data=snap.data?.data() ?? <String,dynamic>{};
      final name=(data['businessName'] ?? 'FNS TRADERS').toString();
      final legal=(data['legalName'] ?? 'BABA FALAK NAZ & SONS TRADERS').toString();
      final address=(data['address'] ?? 'Plot No. A-46, Sector 8/A, Bilal Colony, K.I.A Karachi').toString();
      final phone=(data['phone'] ?? '0334-3738405').toString();
      final tagline=(data['tagline'] ?? 'We Believe in Truth in Business').toString();
      return ListView(padding:const EdgeInsets.all(16),children:[
        const Text('ADMIN SETTINGS',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        Card(child:Column(children:[
          ListTile(leading:const Icon(Icons.store,color:Colors.blue),title:Text(name),subtitle:Text(legal)),
          ListTile(leading:const Icon(Icons.location_on,color:Colors.blue),title:const Text('Business address'),subtitle:Text(address)),
          ListTile(leading:const Icon(Icons.phone,color:Colors.green),title:const Text('Contact'),subtitle:Text(phone)),
          ListTile(leading:const Icon(Icons.format_quote,color:Colors.deepPurple),title:const Text('Bill tagline'),subtitle:Text(tagline)),
          Padding(padding:const EdgeInsets.all(12),child:SizedBox(width:double.infinity,child:FilledButton.icon(
            onPressed:()=>editBusinessSettings(data),icon:const Icon(Icons.edit),label:const Text('Edit Business & Bill Settings')))),
        ])),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [Icon(Icons.bluetooth, color: Colors.blue), SizedBox(width: 8), Text('Bluetooth Thermal Printer', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))]),
              const SizedBox(height: 8),
              Text(selectedPrinterName == null ? 'Abhi printer select nahi hua.' : 'Saved printer: $selectedPrinterName'),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: printerConnecting ? null : connectThermalPrinter,
                icon: printerConnecting ? const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)) : const Icon(Icons.bluetooth_connected),
                label: Text(printerConnecting ? 'Connecting...' : (selectedPrinterName == null ? 'Connect Printer' : 'Reconnect Printer')),
              )),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: printerConnecting ? null : testThermalPrinter,
                  icon: const Icon(Icons.receipt_long),
                  label: const Text('Test Print'),
                ),
                OutlinedButton.icon(
                  onPressed: printerConnecting ? null : disconnectThermalPrinter,
                  icon: const Icon(Icons.bluetooth_disabled),
                  label: const Text('Disconnect'),
                ),
              ]),
              const SizedBox(height: 6),
              const Text('Bluetooth Printer (Black Copper M80-LL) saved device se direct connect hoga. Agle bills isi printer par print honge. A4 Wi-Fi printing alag se available rahegi.', style: TextStyle(color: Colors.black54)),
            ]),
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.inventory_2, color: Colors.blue),
            title: const Text('Product & Inventory'),
            subtitle: const Text('Products tab se item, retail price aur stock; Inventory tab se purchase, sale aur expenses manage karein.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(() => tab = 2),
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.tune, color: Colors.green),
            title: const Text('Minimum Order Limit'),
            subtitle: const Text('Customer ke order ki minimum amount set karein.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminLimitScreen())),
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.receipt_long, color: Colors.blue),
            title: const Text('Invoice settings'),
            subtitle: const Text('Bill tagline, expiry reminder aur footer text edit karein.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => editBusinessSettings(data),
          ),
        ),
        FilledButton.icon(onPressed:()=>FirebaseAuth.instance.signOut(),icon:const Icon(Icons.logout),label:const Text('Log out')),
      ]);
    },
  );

  Future<void> _confirmAppExit() async {
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Exit FNS Admin?'),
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

  @override Widget build(BuildContext context)=>PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) _confirmAppExit();
    },
    child: Scaffold(
    backgroundColor:const Color(0xFFF5F5F5),
    body:SafeArea(child:Column(children:[
      header(),
      Expanded(child:IndexedStack(index:tab,children:[productsTab(),billingTab(),inventoryTab(),invoicesTab(),ordersTab(),backupTab(),settingsTab(),ledgerTab()])),
    ])),
    floatingActionButton: tab == 0
      ? FloatingActionButton.extended(
          onPressed: () => productForm(),
          icon: const Icon(Icons.add),
          label: const Text('Add Product'),
        )
      : null,
    appBar: AppBar(title: const Text('FNS TRADERS'), actions: [PopupMenuButton<int>(tooltip: 'More options', onSelected: (v) => setState(() => tab = v), itemBuilder: (context) => const [PopupMenuItem(value: 6, child: Row(children: [Icon(Icons.settings), SizedBox(width: 10), Text('Settings')])), PopupMenuItem(value: 7, child: Row(children: [Icon(Icons.account_balance_wallet), SizedBox(width: 10), Text('Customer Ledger')]))])]),
    bottomNavigationBar:NavigationBar(selectedIndex:tab < 6 ? tab : 5,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const[
      NavigationDestination(icon:Icon(Icons.inventory_2),label:'Products'),
      NavigationDestination(icon:Icon(Icons.receipt_long),label:'Billing'),
      NavigationDestination(icon:Icon(Icons.inventory),label:'Inventory'),
      NavigationDestination(icon:Icon(Icons.receipt_long),label:'Invoices'),
      NavigationDestination(icon:Icon(Icons.shopping_bag),label:'Orders'),
      NavigationDestination(icon:Icon(Icons.backup),label:'Backup'),
    ]),
  ));
}

// Thermal receipt cleanup: retain only the simple plain-text 80mm layout.
