import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

void main() => runApp(const FnsPdfApp());

class PdfEntry {
  PdfEntry(this.file);
  final File file;
  String get name => file.uri.pathSegments.isEmpty ? 'PDF file' : file.uri.pathSegments.last;
}

class FnsPdfApp extends StatelessWidget {
  const FnsPdfApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FNS PDF',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff075b9a)), useMaterial3: true),
    home: const PdfHome(),
  );
}

class PdfHome extends StatefulWidget {
  const PdfHome({super.key});
  @override
  State<PdfHome> createState() => _PdfHomeState();
}

class _PdfHomeState extends State<PdfHome> {
  final List<PdfEntry> files = [];
  bool busy = false;
  String? error;

  @override
  void initState() { super.initState(); _loadRecent(); }

  Future<Directory> _folder() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/FNS PDF');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _loadRecent() async {
    final dir = await _folder();
    final found = dir.listSync().whereType<File>().where((f) => f.path.toLowerCase().endsWith('.pdf')).toList()
      ..sort((a,b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    if (mounted) setState(() { files..clear()..addAll(found.map(PdfEntry.new)); });
  }

  Future<File> _saveBytes(List<int> bytes, String name) async {
    final dir = await _folder();
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_').replaceAll(RegExp(r'\s+'), ' ').trim();
    final path = '${dir.path}/${safe.toLowerCase().endsWith('.pdf') ? safe : '$safe.pdf'}';
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    await _loadRecent();
    return file;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try { await action(); }
    catch (e) { if (mounted) setState(() => error = e.toString()); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<List<PlatformFile>> _pickPdfs({bool multiple = false}) async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], allowMultiple: multiple, withData: true);
    return result?.files ?? [];
  }

  Future<void> _openPdf() async {
    final picked = await _pickPdfs();
    if (picked.isEmpty) return;
    final item = picked.first;
    final bytes = item.bytes ?? (item.path == null ? null : await File(item.path!).readAsBytes());
    if (bytes == null) throw Exception('Selected PDF read nahi ho saki.');
    final file = await _saveBytes(bytes, item.name);
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PdfViewerScreen(file: file)));
    await _loadRecent();
  }

  Future<void> _imagesToPdf() async {
    final images = await ImagePicker().pickMultiImage(imageQuality: 92, maxWidth: 2400);
    if (images.isEmpty) return;
    final doc = PdfDocument();
    try {
      for (final image in images) {
        final bytes = await image.readAsBytes();
        final page = doc.pages.add();
        final bitmap = PdfBitmap(bytes);
        final pageSize = page.getClientSize();
        final scale = (pageSize.width / bitmap.width).clamp(0.0, pageSize.height / bitmap.height).toDouble();
        final w = bitmap.width * scale, h = bitmap.height * scale;
        page.graphics.drawImage(bitmap, Rect.fromLTWH((pageSize.width-w)/2, (pageSize.height-h)/2, w, h));
      }
      final out = await doc.save();
      final file = await _saveBytes(out, 'Images-${DateTime.now().millisecondsSinceEpoch}.pdf');
      if (mounted) _message('Images PDF mein convert ho gayi: ${file.path.split('/').last}');
    } finally { doc.dispose(); }
  }

  Future<void> _mergePdfs() async {
    final picked = await _pickPdfs(multiple: true);
    if (picked.length < 2) { _message('Merge ke liye kam az kam 2 PDFs select karein.'); return; }
    final target = PdfDocument();
    PdfSection? section;
    final sources = <PdfDocument>[];
    try {
      for (final item in picked) {
        final bytes = item.bytes ?? (item.path == null ? null : await File(item.path!).readAsBytes());
        if (bytes == null) continue;
        final source = PdfDocument(inputBytes: bytes);
        sources.add(source);
        for (var i=0; i<source.pages.count; i++) {
          final template = source.pages[i].createTemplate();
          if (section == null || section.pageSettings.size != template.size) {
            section = target.sections!.add();
            section.pageSettings.size = template.size;
          }
          section.pages.add().graphics.drawPdfTemplate(template, Offset.zero);
        }
      }
      if (target.pages.count == 0) throw Exception('Selected PDFs mein pages nahi mile.');
      final file = await _saveBytes(await target.save(), 'Merged-${DateTime.now().millisecondsSinceEpoch}.pdf');
      if (mounted) _message('PDFs merge ho gayi: ${file.path.split('/').last}');
    } finally { for (final source in sources) { source.dispose(); } target.dispose(); }
  }

  Future<void> _splitPdf() async {
    final picked = await _pickPdfs();
    if (picked.isEmpty) return;
    final item = picked.first;
    final bytes = item.bytes ?? (item.path == null ? null : await File(item.path!).readAsBytes());
    if (bytes == null) throw Exception('PDF read nahi ho saki.');
    final source = PdfDocument(inputBytes: bytes);
    try {
      if (source.pages.count < 2) { _message('Split ke liye PDF mein kam az kam 2 pages hon.'); return; }
      final controller = TextEditingController(text: '1-${source.pages.count}');
      final range = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Split page range'),
        content: TextField(controller: controller, decoration: const InputDecoration(labelText: 'Pages (e.g. 1-3,5)', helperText: 'Page numbers comma ya range se dein.')),
        actions: [TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')), FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text),child:const Text('Create PDF'))],
      ));
      if (range == null) return;
      final indices = <int>{};
      for (final part in range.split(',')) {
        final pair = part.trim().split('-');
        final start = int.tryParse(pair.first.trim());
        final end = pair.length > 1 ? int.tryParse(pair[1].trim()) : start;
        if (start == null || end == null || start < 1 || end < start || end > source.pages.count) throw Exception('Page range invalid hai.');
        for (var p=start; p<=end; p++) { indices.add(p-1); }
      }
      if (indices.isEmpty) throw Exception('Page range enter karein.');
      final out = PdfDocument();
      try {
        PdfSection? section;
        for (final index in indices.toList()..sort()) {
          final template = source.pages[index].createTemplate();
          if (section == null || section.pageSettings.size != template.size) {
            section = out.sections!.add(); section.pageSettings.size = template.size;
          }
          section.pages.add().graphics.drawPdfTemplate(template, Offset.zero);
        }
        final file = await _saveBytes(await out.save(), 'Split-${DateTime.now().millisecondsSinceEpoch}.pdf');
        if (mounted) _message('Selected pages alag PDF mein save ho gaye: ${file.path.split('/').last}');
      } finally { out.dispose(); }
    } finally { source.dispose(); }
  }

  Future<void> _managePdf(PdfEntry entry) async {
    final action = await showModalBottomSheet<String>(context: context, builder: (ctx) => SafeArea(child: Wrap(children: [
      ListTile(leading: const Icon(Icons.visibility),title: const Text('Open / Preview'),onTap:()=>Navigator.pop(ctx,'open')),
      ListTile(leading: const Icon(Icons.compress),title: const Text('Compress PDF'),onTap:()=>Navigator.pop(ctx,'compress')),
      ListTile(leading: const Icon(Icons.rotate_right),title: const Text('Rotate all pages 90°'),onTap:()=>Navigator.pop(ctx,'rotate')),
      ListTile(leading: const Icon(Icons.content_cut),title: const Text('Delete pages'),onTap:()=>Navigator.pop(ctx,'delete')),
      ListTile(leading: const Icon(Icons.ios_share),title: const Text('Share PDF'),onTap:()=>Navigator.pop(ctx,'share')),
      ListTile(leading: const Icon(Icons.print),title: const Text('Print PDF'),onTap:()=>Navigator.pop(ctx,'print')),
      ListTile(leading: const Icon(Icons.drive_file_rename_outline),title: const Text('Rename'),onTap:()=>Navigator.pop(ctx,'rename')),
      ListTile(leading: const Icon(Icons.delete_outline,color:Colors.red),title: const Text('Delete file'),onTap:()=>Navigator.pop(ctx,'remove')),
    ])));
    if (action == null) return;
    await _run(() async {
      if (action == 'open') { if (!mounted) return; await Navigator.push(context,MaterialPageRoute(builder:(_)=>PdfViewerScreen(file:entry.file))); return; }
      if (action == 'share') { await Share.shareXFiles([XFile(entry.file.path)],text:entry.name); return; }
      if (action == 'print') { final bytes=await entry.file.readAsBytes(); await Printing.layoutPdf(onLayout:(_)=>Future.value(bytes)); return; }
      if (action == 'remove') { await entry.file.delete(); await _loadRecent(); return; }
      if (action == 'rename') {
        final controller=TextEditingController(text:entry.name.replaceAll(RegExp(r'\.pdf$',caseSensitive:false),''));
        final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Rename PDF'),content:TextField(controller:controller,decoration:const InputDecoration(labelText:'File name')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text),child:const Text('Save'))]));
        if (name==null||name.trim().isEmpty) return;
        final target=File('${entry.file.parent.path}/${name.trim().replaceAll(RegExp(r'[^A-Za-z0-9._ -]'),'_')}.pdf');
        await entry.file.rename(target.path); await _loadRecent(); return;
      }
      final bytes=await entry.file.readAsBytes();
      final doc=PdfDocument(inputBytes:bytes);
      try {
        if (action=='compress') {
          doc.fileStructure.incrementalUpdate=false;
          doc.compressionLevel=PdfCompressionLevel.best;
        } else if (action=='rotate') {
          for (var i=0;i<doc.pages.count;i++) {
            final page=doc.pages[i];
            page.rotation = page.rotation == PdfPageRotateAngle.rotateAngle0 ? PdfPageRotateAngle.rotateAngle90 : PdfPageRotateAngle.rotateAngle0;
          }
        } else if (action=='delete') {
          if (doc.pages.count<=1) throw Exception('Aakhri page delete nahi kar sakte.');
          final controller=TextEditingController();
          final input=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Delete pages'),content:TextField(controller:controller,decoration:const InputDecoration(labelText:'Page numbers (e.g. 2,4-5)')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text),child:const Text('Delete'))]));
          if(input==null)return;
          final indexes=<int>{};
          for(final part in input.split(',')){final pair=part.trim().split('-');final s=int.tryParse(pair.first.trim()),e=pair.length>1?int.tryParse(pair[1].trim()):s;if(s==null||e==null||s<1||e<s||e>doc.pages.count)throw Exception('Page range invalid hai.');for(var n=s;n<=e;n++){indexes.add(n-1);}}
          if(indexes.length>=doc.pages.count)throw Exception('Kam az kam ek page rehna zaroori hai.');
          for(final index in indexes.toList()..sort((a,b)=>b.compareTo(a))){doc.pages.removeAt(index);}
        }
        final out=await doc.save();
        final replacement=File('${entry.file.path}.tmp');
        await replacement.writeAsBytes(out,flush:true);
        await replacement.rename(entry.file.path);
        await _loadRecent();
        if(mounted)_message('PDF update ho gayi.');
      } finally {doc.dispose();}
    });
  }

  void _message(String message) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message))); }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('FNS PDF',style:TextStyle(fontWeight:FontWeight.bold)),centerTitle:false,actions:[IconButton(onPressed:_loadRecent,icon:const Icon(Icons.refresh))]),
    body: SafeArea(child: Stack(children:[
      ListView(padding:const EdgeInsets.all(16),children:[
        Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xff064b80),Color(0xff1386b8)]),borderRadius:BorderRadius.circular(22)),child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(Icons.picture_as_pdf,color:Colors.white,size:36),SizedBox(height:10),Text('Your PDF workspace',style:TextStyle(color:Colors.white,fontSize:22,fontWeight:FontWeight.bold)),Text('Files stay on this device. No account required.',style:TextStyle(color:Colors.white70))])),
        const SizedBox(height:18),
        GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,mainAxisSpacing:10,crossAxisSpacing:10,childAspectRatio:1.42,children:[
          _tile(Icons.folder_open,'Open PDF','View and manage',_openPdf),
          _tile(Icons.image,'Images to PDF','Convert photos',_imagesToPdf),
          _tile(Icons.merge_type,'Merge PDFs','Combine files',_mergePdfs),
          _tile(Icons.call_split,'Split PDF','Extract pages',_splitPdf),
        ]),
        const SizedBox(height:22),
        Row(children:[const Expanded(child:Text('Recent files',style:TextStyle(fontSize:19,fontWeight:FontWeight.bold))),Text('${files.length} files',style:Theme.of(context).textTheme.bodySmall)]),
        const SizedBox(height:8),
        if(files.isEmpty) const Card(child:Padding(padding:EdgeInsets.all(22),child:Center(child:Text('Abhi koi PDF nahi. Open PDF ya Images to PDF se shuru karein.')))),
        ...files.map((entry)=>Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.picture_as_pdf)),title:Text(entry.name,maxLines:1,overflow:TextOverflow.ellipsis),subtitle:Text('${(entry.file.lengthSync()/1024).toStringAsFixed(0)} KB  •  Tap for actions'),onTap:()=>_managePdf(entry),trailing:const Icon(Icons.more_vert)))),
        const SizedBox(height:20),
        const Text('Tools include compression, page rotation, page deletion, rename, share and print.',style:TextStyle(color:Colors.grey)),
      ]),
      if(busy) Container(color:Colors.black26,child:const Center(child:CircularProgressIndicator())),
      if(error!=null) Positioned(left:12,right:12,bottom:12,child:Material(color:Colors.red.shade50,borderRadius:BorderRadius.circular(12),child:Padding(padding:const EdgeInsets.all(12),child:Text(error!,style:TextStyle(color:Colors.red.shade900))))),
    ])),
  );

  Widget _tile(IconData icon,String title,String sub,Future<void> Function() onTap)=>Card(clipBehavior:Clip.antiAlias,child:InkWell(onTap:busy?null:()=>_run(onTap),child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[Icon(icon,size:28,color:Theme.of(context).colorScheme.primary),const SizedBox(height:8),Text(title,style:const TextStyle(fontWeight:FontWeight.bold)),Text(sub,style:Theme.of(context).textTheme.bodySmall)]))));

}

class PdfViewerScreen extends StatefulWidget {
  const PdfViewerScreen({super.key,required this.file});
  final File file;
  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  late Future<Uint8List> _pdfBytes;

  @override
  void initState() {
    super.initState();
    _pdfBytes = widget.file.readAsBytes();
  }

  void _retry() {
    setState(() {
      _viewerError = null;
      _pdfBytes = widget.file.readAsBytes();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.file.uri.pathSegments.last, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          tooltip: 'Print',
          onPressed: () async {
            try {
              final bytes = await widget.file.readAsBytes();
              await Printing.layoutPdf(onLayout: (_) async => bytes);
            } catch (e) {
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF print error: $e')));
            }
          },
          icon: const Icon(Icons.print),
        ),
        IconButton(
          tooltip: 'Share',
          onPressed: () async {
            try {
              await Share.shareXFiles([XFile(widget.file.path)]);
            } catch (e) {
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF share error: $e')));
            }
          },
          icon: const Icon(Icons.share),
        ),
      ],
    ),
    body: FutureBuilder<Uint8List>(
      future: _pdfBytes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.error_outline, size: 42, color: Colors.red),
              const SizedBox(height: 12),
              const Text('PDF file load nahi ho saki.'),
              const SizedBox(height: 8),
              Text(snapshot.error.toString(), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _retry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
            ]),
          ));
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        return SfPdfViewer.memory(
          snapshot.data!,
          canShowScrollHead: true,
          canShowScrollStatus: true,
          onDocumentLoadFailed: (details) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('PDF viewer error: ${details.description}')),
              );
            }
          },
        );
      },
    ),
  );
}
