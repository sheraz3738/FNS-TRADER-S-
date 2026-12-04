import 'package:flutter/material.dart';

void main() => runApp(const FnsBookingApp());

class FnsBookingApp extends StatelessWidget {
  const FnsBookingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "FNS TRADER'S Booking",
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF168447)),
        scaffoldBackgroundColor: const Color(0xFFF7F9F7),
        useMaterial3: true,
      ),
      home: const BookingHome(),
    );
  }
}

class BookingHome extends StatelessWidget {
  const BookingHome({super.key});

  static const modules = <({String title, IconData icon, String detail})>[
    (title: 'Time Card', icon: Icons.timer_outlined, detail: 'Duty start, break and end time'),
    (title: 'Start Route', icon: Icons.route_outlined, detail: 'Plan and record sales routes'),
    (title: 'Shop Visit', icon: Icons.storefront_outlined, detail: 'Check in and record shop visits'),
    (title: 'Booking', icon: Icons.receipt_long_outlined, detail: 'Create and track customer orders'),
    (title: 'Promotions', icon: Icons.local_offer_outlined, detail: 'Offers and discount campaigns'),
    (title: 'Product Info', icon: Icons.inventory_2_outlined, detail: 'Product catalogue and prices'),
    (title: 'Profile', icon: Icons.account_circle_outlined, detail: 'Account details and settings'),
    (title: 'Report', icon: Icons.assessment_outlined, detail: 'Daily sales and booking reports'),
    (title: 'Dashboard', icon: Icons.dashboard_outlined, detail: 'Business performance overview'),
    (title: 'Sync', icon: Icons.sync_outlined, detail: 'Synchronize saved records'),
    (title: 'Shop Census', icon: Icons.fact_check_outlined, detail: 'Register and manage shops'),
    (title: 'Customer Orders', icon: Icons.shopping_bag_outlined, detail: 'View customer bookings'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1767B2),
        foregroundColor: Colors.white,
        title: const Text("FNS TRADER'S"),
        actions: [
          IconButton(
            tooltip: 'Profile',
            onPressed: () => _show(context, 'Profile', 'Account settings will be connected in the next development stage.'),
            icon: const Icon(Icons.person_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
              color: Colors.white,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Booking & Sales Management', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 5),
                  Text('BA BA FALAK NAZ & SON\'S TRADER\'S', style: TextStyle(color: Colors.grey.shade700)),
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _roleChip(context, 'Admin', Icons.admin_panel_settings_outlined),
                    _roleChip(context, 'Sales Staff', Icons.badge_outlined),
                    _roleChip(context, 'Customer', Icons.shopping_cart_outlined),
                  ]),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(14),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3, crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: .88,
                ),
                itemCount: modules.length,
                itemBuilder: (context, index) {
                  final item = modules[index];
                  return InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _show(context, item.title, item.detail),
                    child: Container(
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xFFE1E9E3))),
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircleAvatar(radius: 27, backgroundColor: const Color(0xFFE8F4EC), child: Icon(item.icon, size: 29, color: const Color(0xFF168447))),
                          const SizedBox(height: 9),
                          Text(item.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.bookmark_border), label: 'Bookings'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
        ],
        onDestinationSelected: (i) {
          const labels = ['Home', 'Bookings', 'Profile'];
          _show(context, labels[i], 'This section will be connected to the live account and database in the next stage.');
        },
        selectedIndex: 0,
      ),
    );
  }

  Widget _roleChip(BuildContext context, String label, IconData icon) => ActionChip(
    avatar: Icon(icon, size: 17, color: const Color(0xFF168447)),
    label: Text(label),
    onPressed: () => _show(context, label, '$label access and role-based login will be configured in the next stage.'),
  );

  void _show(BuildContext context, String title, String message) {
    showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
    ));
  }
}
