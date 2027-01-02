import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OfflineEscPosApp());
}

class BillItem {
  BillItem(this.name, this.qty, this.rate);
  final String name;
  final double qty;
  final double rate;
  double get total => qty * rate;
  Map<String, dynamic> toJson() => {'name': name, 'qty': qty, 'rate': rate};
  factory BillItem.fromJson(Map<String, dynamic> json) => BillItem(
    json['name']?.toString() ?? '',
    (json['qty'] as num?)?.toDouble() ?? 1,
    (json['rate'] as num?)?.toDouble() ?? 0,
  );
}

class OfflineEscPosApp extends StatelessWidget {
  const OfflineEscPosApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FNS POS Offline',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff087a4b)), useMaterial3: true),
    home: const OfflineHome(),
  );
}

class OfflineHome extends StatefulWidget {
  const OfflineHome({super.key});
  @override
  State<OfflineHome> createState() => _OfflineHomeState();
}

class _OfflineHomeState extends State<OfflineHome> {
  final business = TextEditingController();
  final address = TextEditingController();
  final phone = TextEditingController();
  final currency = TextEditingController(text: 'Rs.');
  final customer = TextEditingController();
  final itemName = TextEditingController();
  final itemQty = TextEditingController(text: '1');
  final itemRate = TextEditingController();
  final prefsFuture = SharedPreferences.getInstance();
  final items = <BillItem>[];
  Uint8List? logoBytes;
  String paper = '80mm';
  String? printerMac;
  String? printerName;
  bool printerConnected = false;
  bool busy = false;
  List<BluetoothInfo> paired = [];
  List<Map<String, dynamic>> history = [];

  double get total => items.fold(0, (sum, item) => sum + item.total);
  double get paperWidth => paper == '58mm' ? 58 : 80;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    business.dispose(); address.dispose(); phone.dispose(); currency.dispose();
    customer.dispose(); itemName.dispose(); itemQty.dispose(); itemRate.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await prefsFuture;
    business.text = p.getString('offline_business') ?? '';
    address.text = p.getString('offline_address') ?? '';
    phone.text = p.getString('offline_phone') ?? '';
    currency.text = p.getString('offline_currency') ?? 'Rs.';
    final logo = p.getString('offline_logo');
    if (logo != null && logo.isNotEmpty) logoBytes = base64Decode(logo);
    printerMac = p.getString('offline_printer_mac');
    printerName = p.getString('offline_printer_name');
    history = (p.getStringList('offline_bill_history') ?? [])
      .map((e) => Map<String, dynamic>.from(jsonDecode(e) as Map)).toList();
    if (mounted) setState(() {});
  }

  Future<void> _saveSettings() async {
    final p = await prefsFuture;
    await p.setString('offline_business', business.text.trim());
    await p.setString('offline_address', address.text.trim());
    await p.setString('offline_phone', phone.text.trim());
    await p.setString('offline_currency', currency.text.trim().isEmpty ? 'Rs.' : currency.text.trim());
    if (logoBytes != null) await p.setString('offline_logo', base64Encode(logoBytes!));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Business profile device mein save ho gaya.')));
  }

  Future<void> _pickLogo() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 88, maxWidth: 1200);
    if (file == null) return;
    logoBytes = await file.readAsBytes();
    await _saveSettings();
    if (mounted) setState(() {});
  }

  void _addItem() {
    final name = itemName.text.trim();
    final qty = double.tryParse(itemQty.text.trim()) ?? 0;
    final rate = double.tryParse(itemRate.text.trim()) ?? -1;
    if (name.isEmpty || qty <= 0 || rate < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Item, quantity aur valid rate enter karein.')));
      return;
    }
    setState(() {
      items.add(BillItem(name, qty, rate));
      itemName.clear(); itemQty.text = '1'; itemRate.clear();
    });
  }

  Future<Uint8List> _makePdf(PdfPageFormat _) async {
    final doc = pw.Document();
    final width = paperWidth * PdfPageFormat.mm;
    final logo = logoBytes == null ? null : pw.MemoryImage(logoBytes!);
    final height = (58 + items.length * 7.5 + (logo == null ? 0 : 3) + (address.text.trim().isEmpty ? 0 : 4) + (phone.text.trim().isEmpty ? 0 : 4) + (customer.text.trim().isEmpty ? 0 : 4)).clamp(65, 900).toDouble() * PdfPageFormat.mm;
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(width, height, marginAll: 3 * PdfPageFormat.mm),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (logo != null) pw.Center(child: pw.Image(logo, width: width * .48, height: 22 * PdfPageFormat.mm, fit: pw.BoxFit.contain)),
          pw.Center(child: pw.Text(business.text.trim().isEmpty ? 'BUSINESS NAME' : business.text.trim(), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold))),
          if (address.text.trim().isNotEmpty) pw.Center(child: pw.Text(address.text.trim(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
          if (phone.text.trim().isNotEmpty) pw.Center(child: pw.Text('Phone: ${phone.text.trim()}', style: const pw.TextStyle(fontSize: 8))),
          pw.SizedBox(height: 5),
          pw.Divider(thickness: .7),
          pw.Text('Date: ${DateTime.now().toString().substring(0, 16)}', style: const pw.TextStyle(fontSize: 8)),
          if (customer.text.trim().isNotEmpty) pw.Text('Customer: ${customer.text.trim()}', style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(height: 5),
          pw.Table(
            border: pw.TableBorder(bottom: pw.BorderSide(width: .5)),
            columnWidths: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(1.3), 2: const pw.FlexColumnWidth(1.8), 3: const pw.FlexColumnWidth(2)},
            children: [
              pw.TableRow(children: ['ITEM','QTY','RATE','TOTAL'].map((e) => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 3), child: pw.Text(e, style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)))).toList()),
              ...items.map((item) => pw.TableRow(children: [
                pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 3), child: pw.Text(item.name, style: const pw.TextStyle(fontSize: 8))),
                pw.Text(item.qty.toStringAsFixed(item.qty % 1 == 0 ? 0 : 2), style: const pw.TextStyle(fontSize: 8)),
                pw.Text(item.rate.toStringAsFixed(2), style: const pw.TextStyle(fontSize: 8)),
                pw.Text(item.total.toStringAsFixed(2), style: const pw.TextStyle(fontSize: 8)),
              ])),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('TOTAL: ${currency.text} ${total.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold))),
          pw.SizedBox(height: 12),
          pw.Center(child: pw.Text('Thank you!', style: const pw.TextStyle(fontSize: 8))),
        ],
      ),
    ));
    return doc.save();
  }

  Future<Uint8List> _makeA4Pdf() async {
    final doc = pw.Document();
    final logo = logoBytes == null ? null : pw.MemoryImage(logoBytes!);
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (context) => [
        if (logo != null) pw.Center(child: pw.Image(logo, width: 115, height: 72, fit: pw.BoxFit.contain)),
        pw.Center(child: pw.Text(business.text.trim().isEmpty ? 'BUSINESS NAME' : business.text.trim(), style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold))),
        if (address.text.trim().isNotEmpty) pw.Center(child: pw.Text(address.text.trim(), textAlign: pw.TextAlign.center)),
        if (phone.text.trim().isNotEmpty) pw.Center(child: pw.Text('Phone: ${phone.text.trim()}')),
        pw.SizedBox(height: 18),
        pw.Divider(thickness: 1),
        pw.Text('Date: ${DateTime.now().toString().substring(0, 16)}'),
        if (customer.text.trim().isNotEmpty) pw.Text('Customer: ${customer.text.trim()}'),
        pw.SizedBox(height: 14),
        pw.Table(
          border: pw.TableBorder.all(width: .5),
          columnWidths: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(1.2), 2: const pw.FlexColumnWidth(1.8), 3: const pw.FlexColumnWidth(2)},
          children: [
            pw.TableRow(decoration: const pw.BoxDecoration(color: PdfColors.grey200), children: ['ITEM','QTY','RATE','TOTAL'].map((e) => pw.Padding(padding: const pw.EdgeInsets.all(7), child: pw.Text(e, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)))).toList()),
            ...items.map((item) => pw.TableRow(children: [
              pw.Padding(padding: const pw.EdgeInsets.all(7), child: pw.Text(item.name)),
              pw.Padding(padding: const pw.EdgeInsets.all(7), child: pw.Text(item.qty.toStringAsFixed(item.qty % 1 == 0 ? 0 : 2))),
              pw.Padding(padding: const pw.EdgeInsets.all(7), child: pw.Text(item.rate.toStringAsFixed(2))),
              pw.Padding(padding: const pw.EdgeInsets.all(7), child: pw.Text(item.total.toStringAsFixed(2))),
            ])),
          ],
        ),
        pw.SizedBox(height: 16),
        pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('TOTAL: ${currency.text} ${total.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold))),
        pw.SizedBox(height: 28),
        pw.Center(child: pw.Text('Thank you!')),
      ],
    ));
    return doc.save();
  }

  Future<void> _printA4Wifi() async {
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pehle bill mein item add karein.')));
      return;
    }
    await _saveSettings();
    try {
      await Printing.layoutPdf(
        name: 'Business-A4-Bill',
        onLayout: (_) => _makeA4Pdf(),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('A4 Wi-Fi print error: $e')));
    }
  }

  Future<void> _previewDownload() async {
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pehle bill mein item add karein.')));
      return;
    }
    await _saveSettings();
    if (!mounted) return;
    showDialog(context: context, builder: (ctx) => Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(title: Text('Thermal Bill Preview — $paper'), actions: [
          IconButton(tooltip: 'Download / Share PDF', icon: const Icon(Icons.download), onPressed: () async {
            final bytes = await _makePdf(PdfPageFormat.undefined);
            await Printing.sharePdf(bytes: bytes, filename: 'thermal-bill-${DateTime.now().millisecondsSinceEpoch}.pdf');
          }),
        ]),
        body: PdfPreview(
          build: _makePdf,
          canChangePageFormat: false,
          canChangeOrientation: false,
          allowPrinting: true,
          allowSharing: true,
          pdfFileName: 'thermal-bill.pdf',
        ),
      ),
    ));
  }

  Future<void> _connectPrinter() async {
    final status = await Permission.bluetoothConnect.request();
    await Permission.bluetoothScan.request();
    if (!status.isGranted) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bluetooth permission allow karein.')));
      return;
    }
    final devices = await PrintBluetoothThermal.pairedBluetooths;
    if (!mounted) return;
    if (devices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pehle Android Bluetooth settings mein printer pair karein.')));
      return;
    }
    final selected = await showModalBottomSheet<BluetoothInfo>(context: context, builder: (ctx) => SafeArea(child: ListView(
      shrinkWrap: true,
      children: [const ListTile(title: Text('Paired Bluetooth Printers')),...devices.map((d) => ListTile(leading: const Icon(Icons.print), title: Text(d.name), subtitle: Text(d.macAdress), onTap: () => Navigator.pop(ctx, d)))],
    )));
    if (selected == null) return;
    final ok = await PrintBluetoothThermal.connect(macPrinterAddress: selected.macAdress).timeout(const Duration(seconds: 20), onTimeout: () => false);
    final p = await prefsFuture;
    if (ok) {
      printerMac = selected.macAdress; printerName = selected.name;
      await p.setString('offline_printer_mac', printerMac!);
      await p.setString('offline_printer_name', printerName!);
    }
    if (mounted) setState(() => printerConnected = ok);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Printer connected: ${selected.name}' : 'Printer connect nahi hua.')));
  }

  Future<void> _printThermal() async {
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pehle bill mein item add karein.')));
      return;
    }
    if (busy) return;
    setState(() => busy = true);
    try {
      var connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected && printerMac != null) connected = await PrintBluetoothThermal.connect(macPrinterAddress: printerMac!).timeout(const Duration(seconds: 20), onTimeout: () => false);
      if (!connected) {
        await _connectPrinter();
        connected = await PrintBluetoothThermal.connectionStatus;
      }
      if (!connected) return;
      final bytes = await _makePdf(PdfPageFormat.undefined);
      final raster = await Printing.raster(bytes, dpi: 203).toList();
      if (raster.isEmpty) throw Exception('Bill image render nahi hui.');
      final profile = await CapabilityProfile.load();
      final generator = Generator(paper == '58mm' ? PaperSize.mm58 : PaperSize.mm80, profile);
      final maxWidth = paper == '58mm' ? 384 : 576;
      final out = <int>[]..addAll(generator.reset());
      for (final page in raster) {
        final png = await page.toPng();
        final decoded = img.decodeImage(png);
        if (decoded == null) continue;
        // Remove the blank PDF page margins before sending pixels to ESC/POS.
        var minX = decoded.width, minY = decoded.height, maxX = -1, maxY = -1;
        for (var y = 0; y < decoded.height; y += 2) {
          for (var x = 0; x < decoded.width; x += 2) {
            final p = decoded.getPixel(x, y);
            final luminance = (p.r.toInt() * 299 + p.g.toInt() * 587 + p.b.toInt() * 114) ~/ 1000;
            if (luminance < 247) {
              if (x < minX) minX = x;
              if (x > maxX) maxX = x;
              if (y < minY) minY = y;
              if (y > maxY) maxY = y;
            }
          }
        }
        if (maxX < minX || maxY < minY) continue;
        minX = (minX - 3).clamp(0, decoded.width - 1).toInt();
        minY = (minY - 3).clamp(0, decoded.height - 1).toInt();
        maxX = (maxX + 3).clamp(0, decoded.width - 1).toInt();
        maxY = (maxY + 3).clamp(0, decoded.height - 1).toInt();
        final cropped = img.copyCrop(decoded, x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1);
        final resized = img.copyResize(cropped, width: maxWidth, interpolation: img.Interpolation.average);
        // Normalize to a clean monochrome bitmap; avoids dark/solid output on ESC/POS heads.
        for (var y = 0; y < resized.height; y++) {
          for (var x = 0; x < resized.width; x++) {
            final p = resized.getPixel(x, y);
            final luminance = (p.r.toInt() * 299 + p.g.toInt() * 587 + p.b.toInt() * 114) ~/ 1000;
            final value = luminance < 176 ? 0 : 255;
            resized.setPixelRgb(x, y, value, value, value);
          }
        }
        out.addAll(generator.imageRaster(resized, align: PosAlign.center));
      }
      if (out.length <= generator.reset().length) throw Exception('Bill mein printable content nahi mila.');
      out.addAll(generator.feed(0));
      out.addAll(generator.cut());
      final ok = await PrintBluetoothThermal.writeBytes(out).timeout(const Duration(seconds: 60), onTimeout: () => false);
      if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Print send nahi hua. Printer connection check karein.')));
      if (ok) await _saveBillHistory();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Print error: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _saveBillHistory() async {
    final record = {'date': DateTime.now().toIso8601String(), 'customer': customer.text.trim(), 'total': total, 'items': items.map((e) => e.toJson()).toList()};
    history.insert(0, record);
    if (history.length > 100) history.removeLast();
    final p = await prefsFuture;
    await p.setStringList('offline_bill_history', history.map(jsonEncode).toList());
    if (mounted) setState(() {});
  }

  Future<void> _settingsDialog() async {
    await showDialog(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Business Profile'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: business, decoration: const InputDecoration(labelText: 'Business / Shop Name')),
        TextField(controller: address, decoration: const InputDecoration(labelText: 'Address')),
        TextField(controller: phone, decoration: const InputDecoration(labelText: 'Phone')),
        TextField(controller: currency, decoration: const InputDecoration(labelText: 'Currency (e.g. Rs.)')),
        const SizedBox(height: 10),
        OutlinedButton.icon(onPressed: _pickLogo, icon: const Icon(Icons.image), label: const Text('Choose Business Logo')),
        if (logoBytes != null) SizedBox(height: 60, child: Image.memory(logoBytes!, fit: BoxFit.contain)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')), FilledButton(onPressed: () async { await _saveSettings(); if (ctx.mounted) Navigator.pop(ctx); }, child: const Text('Save Profile'))],
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('FNS POS Offline'),
      actions: [
        IconButton(tooltip: 'Business Profile', onPressed: _settingsDialog, icon: const Icon(Icons.store)),
        IconButton(tooltip: 'Connect Printer', onPressed: _connectPrinter, icon: const Icon(Icons.bluetooth)),
        PopupMenuButton<String>(onSelected: (v) => setState(() => paper = v), itemBuilder: (_) => const [PopupMenuItem(value: '58mm', child: Text('58mm Printer')), PopupMenuItem(value: '80mm', child: Text('80mm Printer'))], child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Center(child: Text(paper)))),
      ],
    ),
    body: ListView(padding: const EdgeInsets.all(14), children: [
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
        if (logoBytes != null) SizedBox(width: 58, height: 58, child: Image.memory(logoBytes!, fit: BoxFit.contain)) else const CircleAvatar(child: Icon(Icons.receipt_long)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(business.text.isEmpty ? 'Set up your business' : business.text, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          Text(printerConnected ? 'Printer: Connected' : printerName == null ? 'Offline mode • No internet required' : 'Saved printer: $printerName', style: TextStyle(color: printerConnected ? Colors.green : Colors.grey)),
        ])),
      ]))),
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('New Bill', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        TextField(controller: customer, decoration: const InputDecoration(labelText: 'Customer Name (optional)')),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(flex: 4, child: TextField(controller: itemName, decoration: const InputDecoration(labelText: 'Item / Product'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: TextField(controller: itemQty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Qty'))),
          const SizedBox(width: 8),
          Expanded(flex: 3, child: TextField(controller: itemRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Rate'))),
        ]),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerRight, child: FilledButton.icon(onPressed: _addItem, icon: const Icon(Icons.add), label: const Text('Add Item'))),
        const Divider(),
        if (items.isEmpty) const Padding(padding: EdgeInsets.all(18), child: Center(child: Text('Abhi koi item add nahi hua.')))
        else ...items.asMap().entries.map((entry) {
          final i = entry.key; final item = entry.value;
          return ListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            title: Text(item.name),
            subtitle: Text('${item.qty} × ${currency.text} ${item.rate.toStringAsFixed(2)}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${currency.text} ${item.total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
              IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red), onPressed: () => setState(() => items.removeAt(i))),
            ]),
          );
        }),
        const Divider(),
        Align(alignment: Alignment.centerRight, child: Text('TOTAL  ${currency.text} ${total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
      ]))),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(onPressed: _previewDownload, icon: const Icon(Icons.picture_as_pdf), label: const Text('Preview / Download PDF')),
        FilledButton.tonalIcon(onPressed: busy ? null : _printThermal, icon: const Icon(Icons.print), label: Text(busy ? 'Printing...' : 'Print Thermal')),
        OutlinedButton.icon(onPressed: _printA4Wifi, icon: const Icon(Icons.print_outlined), label: const Text('Print A4 Wi-Fi')),
        OutlinedButton.icon(onPressed: _settingsDialog, icon: const Icon(Icons.settings), label: const Text('Business Settings')),
      ]),
      const SizedBox(height: 14),
      Card(child: ExpansionTile(title: Text('Saved Bills (${history.length})'), children: history.take(20).map((bill) => ListTile(
        leading: const Icon(Icons.receipt),
        title: Text((bill['customer']?.toString().isNotEmpty ?? false) ? bill['customer'].toString() : 'Walk-in Customer'),
        subtitle: Text(bill['date']?.toString() ?? ''),
        trailing: Text('${currency.text} ${(bill['total'] as num? ?? 0).toStringAsFixed(2)}'),
      )).toList())),
      const Padding(padding: EdgeInsets.all(12), child: Text('Your business profile, products in the current bill, and bill history stay on this device. Internet and cloud login are not required.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey, fontSize: 12))),
    ]),
  );
}
