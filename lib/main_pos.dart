import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'firebase_options.dart';
import 'print_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const FnsPosApp());
}

class FnsPosApp extends StatelessWidget {
  const FnsPosApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'FNS TRADERS POS',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.green), useMaterial3: true),
    home: const PosAuthGate(),
  );
}

class PosAuthGate extends StatelessWidget {
  const PosAuthGate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: FirebaseAuth.instance.authStateChanges(),
    builder: (context, snap) {
      if (snap.connectionState == ConnectionState.waiting) return const Scaffold(body: Center(child: CircularProgressIndicator()));
      if (snap.hasData) {
        if (snap.data?.email == 'customer_3343738405@fns.com') return const PosScreen();
        return Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('POS access sirf authorized account ke liye hai.'),
          FilledButton(onPressed: () => FirebaseAuth.instance.signOut(), child: const Text('Logout')),
        ])));
      }
      return const PosLoginScreen();
    },
  );
}

class PosLoginScreen extends StatefulWidget {
  const PosLoginScreen({super.key});
  @override State<PosLoginScreen> createState() => _PosLoginScreenState();
}
class _PosLoginScreenState extends State<PosLoginScreen> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String error = '';
  Future<void> login() async {
    setState(() { busy = true; error = ''; });
    try { await FirebaseAuth.instance.signInWithEmailAndPassword(email: email.text.trim(), password: password.text); }
    on FirebaseAuthException catch (e) { if (mounted) setState(() => error = e.message ?? 'Login nahi hua.'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override void dispose() { email.dispose(); password.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('FNS TRADERS — POS Login')),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Padding(
      padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.point_of_sale, size: 72, color: Colors.green),
        const Text('POINT OF SALE', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 18),
        TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Admin Email', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: password, obscureText: true, onSubmitted: (_) => login(), decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder())),
        if (error.isNotEmpty) Text(error, style: const TextStyle(color: Colors.red)),
        const SizedBox(height: 14),
        FilledButton(onPressed: busy ? null : login, child: Text(busy ? 'Please wait...' : 'LOGIN')),
      ]),
    ))),
  );
}

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});
  @override State<PosScreen> createState() => _PosScreenState();
}
class _PosScreenState extends State<PosScreen> {
  static const categories = ['All','General Items','Syrup','Tablet','Capsule','Injection','Sachet','Surgical','BP Monitor','Glucometer','Stethoscope','Medical Equipment','Other'];
  String category = 'All';
  String search = '';
  final Map<String, Map<String, dynamic>> cart = {};
  final customer = TextEditingController();
  final phone = TextEditingController();
  bool saving = false;
  double get total => cart.values.fold(0, (v, p) => v + ((p['rate'] as num).toDouble() * (p['qty'] as int)));
  void add(DocumentSnapshot<Map<String,dynamic>> doc) {
    final d = doc.data()!;
    final id = doc.id;
    setState(() {
      if (cart.containsKey(id)) { cart[id]!['qty'] = (cart[id]!['qty'] as int) + 1; }
      else { cart[id] = {'name': d['name'] ?? 'Item', 'rate': (d['retailPrice'] ?? d['price'] ?? 0), 'qty': 1, 'category': d['category'] ?? ''}; }
    });
  }
  Future<void> checkout() async {
    if (cart.isEmpty || saving) return;
    setState(() => saving = true);
    try {
      final counter = FirebaseFirestore.instance.collection('counters').doc('posInvoice');
      final number = await FirebaseFirestore.instance.runTransaction<int>((tx) async {
        final snap = await tx.get(counter);
        final next = ((snap.data()?['nextNumber'] ?? 1) as num).toInt();
        tx.set(counter, {'nextNumber': next + 1}, SetOptions(merge: true));
        return next;
      });
      final items = cart.values.map((p) => {
        'name': p['name'], 'qty': p['qty'], 'rate': p['rate'],
        'discount': 0, 'discountRate': p['rate'], 'total': (p['rate'] as num).toDouble() * (p['qty'] as int),
        'category': p['category'],
      }).toList();
      await FirebaseFirestore.instance.collection('invoices').add({
        'invoiceNo': number.toString(), 'customerName': customer.text.trim().isEmpty ? 'Walk-in Customer' : customer.text.trim(),
        'phone': phone.text.trim(), 'address': '', 'items': items, 'subtotal': total,
        'itemDiscountTotal': 0, 'discount': 0, 'total': total, 'source': 'POS',
        'createdAt': FieldValue.serverTimestamp(),
      });
      final receipt = {
        'orderNo': number, 'date': DateTime.now().toString().substring(0,16),
        'customerName': customer.text.trim().isEmpty ? 'Walk-in Customer' : customer.text.trim(),
        'mobile': phone.text.trim(), 'storeName': 'FNS TRADERS', 'items': items, 'total': total,
      };
      if (mounted) {
        await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('Sale Complete'),
          content: Text('Invoice #$number\nTotal: Rs. ${total.toStringAsFixed(0)}'),
          actions: [
            TextButton(onPressed: () async { Navigator.pop(ctx); await PrintService.printBluetoothThermal(receipt); }, child: const Text('Print')),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ));
        setState(() { cart.clear(); customer.clear(); phone.clear(); });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sale save nahi hui: $e')));
    } finally { if (mounted) setState(() => saving = false); }
  }
  @override void dispose() { customer.dispose(); phone.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('FNS TRADERS POS'), actions: [
      IconButton(tooltip: 'Logout', onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
    ]),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(8), child: TextField(
        onChanged: (v) => setState(() => search = v.toLowerCase()),
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Product search', border: OutlineInputBorder()),
      )),
      SizedBox(height: 46, child: ListView(scrollDirection: Axis.horizontal, children: categories.map((c) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3), child: ChoiceChip(label: Text(c), selected: category == c, onSelected: (_) => setState(() => category = c)),
      )).toList())),
      Expanded(child: StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
        stream: FirebaseFirestore.instance.collection('products').snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return const Center(child: Text('Products load nahi huay. Firestore Rules check karein.'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snap.data!.docs.where((d) {
            final x = d.data();
            final name = (x['name'] ?? '').toString().toLowerCase();
            final cat = (x['category'] ?? '').toString();
            return (category == 'All' || cat == category) && name.contains(search);
          }).toList();
          if (docs.isEmpty) return const Center(child: Text('Is category mein product nahi mila.'));
          return ListView.builder(itemCount: docs.length, itemBuilder: (ctx, i) {
            final d = docs[i].data();
            return ListTile(
              title: Text((d['name'] ?? 'Product').toString()),
              subtitle: Text('${d['category'] ?? ''}  •  Stock: ${d['stock'] ?? 0}'),
              trailing: FilledButton.tonal(onPressed: () => add(docs[i]), child: Text('Rs. ${d['retailPrice'] ?? d['price'] ?? 0}  +')),
            );
          });
        },
      )),
      Container(
        padding: const EdgeInsets.all(10), color: Colors.green.shade50,
        child: Column(children: [
          Row(children: [const Text('Cart', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), const Spacer(), Text('${cart.length} items')]),
          if (cart.isNotEmpty) SizedBox(height: 115, child: ListView(children: cart.entries.map((e) => ListTile(
            dense: true, title: Text(e.value['name'].toString()),
            subtitle: Text('Rs. ${e.value['rate']} × ${e.value['qty']}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(onPressed: () => setState(() { e.value['qty'] = (e.value['qty'] as int) - 1; if ((e.value['qty'] as int) <= 0) cart.remove(e.key); }), icon: const Icon(Icons.remove_circle_outline)),
              IconButton(onPressed: () => setState(() => e.value['qty'] = (e.value['qty'] as int) + 1), icon: const Icon(Icons.add_circle_outline)),
            ]),
          )).toList())),
          Row(children: [
            Expanded(child: TextField(controller: customer, decoration: const InputDecoration(isDense: true, labelText: 'Customer'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(isDense: true, labelText: 'Phone'))),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: Text('TOTAL: Rs. ${total.toStringAsFixed(0)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
            FilledButton.icon(onPressed: cart.isEmpty || saving ? null : checkout, icon: const Icon(Icons.receipt_long), label: Text(saving ? 'Saving...' : 'Complete Sale')),
          ]),
        ]),
      ),
    ]),
  );
}
