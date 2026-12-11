import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image/image.dart' as img;

// ===== عدّل هذين السطرين =====
const baseUrl = 'https://YOUR-SERVER.onrender.com';
const botUsername = '@YOUR_BOT';
// =============================

final nf = NumberFormat('#,###');
String newId() => DateTime.now().microsecondsSinceEpoch.toString();
String money(num n) => '${nf.format(n)} ${S.d['currency']}';

class S {
  static Map<String, dynamic> d = {'store': 'متجري', 'currency': 'د.ع', 'paper': 58, 'auto': true, 'mac': '', 'pname': ''};
}

class Api {
  static String? token;
  static late SharedPreferences sp;
  static VoidCallback? onLogout;
  static Future<void> init() async { sp = await SharedPreferences.getInstance(); token = sp.getString('token'); }
  static Map<String, String> get h => {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'};
  static Future<Map> post(String p, Map b) async {
    final r = await http.post(Uri.parse(baseUrl + p), headers: h, body: jsonEncode(b));
    final j = jsonDecode(r.body) as Map;
    if (r.statusCode >= 400) throw (j['error'] ?? 'error');
    return j;
  }
  static Future<List<Map<String, dynamic>>> list(String c) async {
    final r = await http.get(Uri.parse('$baseUrl/c/$c'), headers: h);
    if (r.statusCode == 401) { await logout(); return []; }
    return (jsonDecode(r.body) as List).cast<Map<String, dynamic>>();
  }
  static Future<void> put(String c, String id, Map d) => http.put(Uri.parse('$baseUrl/c/$c/$id'), headers: h, body: jsonEncode(d));
  static Future<void> del(String c, String id) => http.delete(Uri.parse('$baseUrl/c/$c/$id'), headers: h);
  static Future<void> logout() async { token = null; await sp.remove('token'); onLogout?.call(); }
}

class Printer {
  static Future<bool> perms() async {
    final s = await [Permission.bluetoothConnect, Permission.bluetoothScan, Permission.location].request();
    return s[Permission.bluetoothConnect]?.isGranted ?? false;
  }
  static Future<bool> ensureConnected() async {
    if (await PrintBluetoothThermal.connectionStatus) return true;
    final mac = S.d['mac'] as String;
    if (mac.isEmpty) return false;
    if (!await perms()) return false;
    return PrintBluetoothThermal.connect(macPrinterAddress: mac);
  }
  static Future<img.Image> render(List<String> lines) async {
    final w = (S.d['paper'] == 80 ? 576 : 384).toDouble();
    final tps = lines.map((l) {
      final t = TextPainter(
        text: TextSpan(text: l, style: const TextStyle(color: Colors.black, fontSize: 24, fontWeight: FontWeight.w600)),
        textDirection: TextDirection.rtl, textAlign: TextAlign.center);
      t.layout(minWidth: w, maxWidth: w);
      return t;
    }).toList();
    final hgt = tps.fold<double>(0, (s, t) => s + t.height + 4) + 20;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Rect.fromLTWH(0, 0, w, hgt), Paint()..color = Colors.white);
    double y = 0;
    for (final t in tps) { t.paint(c, Offset(0, y)); y += t.height + 4; }
    final im = await rec.endRecording().toImage(w.toInt(), hgt.ceil());
    final bd = await im.toByteData(format: ui.ImageByteFormat.png);
    return img.decodePng(bd!.buffer.asUint8List())!;
  }
  static Future<String?> printLines(List<String> lines) async {
    if (!await ensureConnected()) return 'الطابعة غير متصلة. اخترها من الإعدادات.';
    final prof = await CapabilityProfile.load();
    final g = Generator(S.d['paper'] == 80 ? PaperSize.mm80 : PaperSize.mm58, prof);
    final image = await render(lines);
    final bytes = <int>[...g.reset(), ...g.imageRaster(image), ...g.feed(3), ...g.cut()];
    final ok = await PrintBluetoothThermal.writeBytes(bytes);
    return ok ? null : 'فشلت الطباعة';
  }
  static List<String> receipt(Map s) {
    final dt = DateFormat('yyyy/MM/dd  HH:mm').format(DateTime.parse(s['date']));
    final debt = (s['total'] as num) - (s['paid'] as num);
    return [
      S.d['store'], dt, '--------------------------------',
      for (final i in s['items']) '${i['name']}  ×${i['qty']}  ${money((i['price'] as num) * (i['qty'] as num))}',
      '--------------------------------',
      'المجموع: ${money(s['total'])}',
      'المدفوع: ${money(s['paid'])}',
      if (debt > 0) 'المتبقي (دين): ${money(debt)}',
      if (s['customerName'] != null) 'الزبون: ${s['customerName']}',
      'شكراً لزيارتكم',
    ].map((e) => e.toString()).toList();
  }
}

void toast(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.init();
  runApp(const CashierApp());
}

class CashierApp extends StatefulWidget {
  const CashierApp({super.key});
  @override
  State<CashierApp> createState() => _CashierAppState();
}

class _CashierAppState extends State<CashierApp> {
  @override
  void initState() { super.initState(); Api.onLogout = () => setState(() {}); }
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'الكاشير',
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF0F766E)),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: Api.token != null ? const Home() : LoginPage(onDone: () => setState(() {})),
      );
}

class LoginPage extends StatefulWidget {
  final VoidCallback onDone;
  const LoginPage({super.key, required this.onDone});
  @override
  State<LoginPage> createState() => _LoginState();
}

class _LoginState extends State<LoginPage> {
  final ph = TextEditingController(), code = TextEditingController();
  bool sent = false, busy = false;
  String? err;
  Future<void> run(Future<void> Function() f) async {
    setState(() { busy = true; err = null; });
    try { await f(); } catch (e) {
      err = e == 'not_linked' ? 'رقمك غير مربوط. افتح $botUsername في تيليجرام، اضغط Start ثم شارك رقمك.'
          : e == 'bad_code' ? 'الرمز خاطئ أو منتهي' : 'تعذّر الاتصال بالخادم';
    }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.point_of_sale, size: 84, color: Theme.of(context).colorScheme.primary),
                const SizedBox(height: 12),
                const Text('تسجيل الدخول', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                const SizedBox(height: 24),
                TextField(controller: ph, keyboardType: TextInputType.phone, textDirection: TextDirection.ltr, enabled: !sent,
                    decoration: const InputDecoration(labelText: 'رقم الهاتف (07xxxxxxxxx)', border: OutlineInputBorder(), prefixIcon: Icon(Icons.phone))),
                if (sent) ...[
                  const SizedBox(height: 14),
                  TextField(controller: code, keyboardType: TextInputType.number, textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(labelText: 'رمز التحقق من تيليجرام', border: OutlineInputBorder(), prefixIcon: Icon(Icons.lock))),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity, height: 50,
                  child: FilledButton(
                    onPressed: busy ? null : () => run(() async {
                      if (!sent) { await Api.post('/otp/request', {'phone': ph.text}); sent = true; }
                      else {
                        final r = await Api.post('/otp/verify', {'phone': ph.text, 'code': code.text.trim()});
                        Api.token = r['token']; await Api.sp.setString('token', Api.token!); widget.onDone();
                      }
                    }),
                    child: busy ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Text(sent ? 'دخول' : 'إرسال الرمز'),
                  ),
                ),
                if (sent) TextButton(onPressed: () => setState(() => sent = false), child: const Text('تغيير الرقم')),
                if (err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(err!, style: const TextStyle(color: Colors.red), textAlign: TextAlign.center)),
              ]),
            ),
          ),
        ),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int i = 0;
  @override
  void initState() {
    super.initState();
    Api.list('settings').then((l) {
      for (final s in l) { if (s['id'] == 'main') { S.d.addAll(s..remove('id')); } }
      if (mounted) setState(() {});
    });
  }
  @override
  Widget build(BuildContext context) {
    final pages = [const SalePage(), const ProductsPage(), const DebtsPage(), const ReportsPage(), const SettingsPage()];
    return Scaffold(
      body: SafeArea(child: pages[i]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: i,
        onDestinationSelected: (v) => setState(() => i = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.shopping_cart), label: 'البيع'),
          NavigationDestination(icon: Icon(Icons.inventory_2), label: 'المنتجات'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet), label: 'الديون'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: 'التقارير'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'الإعدادات'),
        ],
      ),
    );
  }
}

// ---------------- البيع ----------------
class SalePage extends StatefulWidget {
  const SalePage({super.key});
  @override
  State<SalePage> createState() => _SaleState();
}

class _SaleState extends State<SalePage> {
  List<Map<String, dynamic>> products = [], customers = [];
  Map<String, int> cart = {};
  bool loading = true;
  String q = '';
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try { products = await Api.list('products'); customers = await Api.list('customers'); } catch (_) {}
    if (mounted) setState(() => loading = false);
  }
  num get total => cart.entries.fold<num>(0, (s, e) {
        final p = products.firstWhere((p) => p['id'] == e.key, orElse: () => {});
        return s + ((p['price'] ?? 0) as num) * e.value;
      });
  Future<void> checkout() async {
    final res = await showDialog<Map>(context: context, builder: (_) => PayDialog(total: total, customers: customers));
    if (res == null) return;
    final items = cart.entries.map((e) {
      final p = products.firstWhere((p) => p['id'] == e.key);
      return {'name': p['name'], 'price': p['price'], 'qty': e.value};
    }).toList();
    final paid = res['paid'] as num;
    final sale = {'id': newId(), 'date': DateTime.now().toIso8601String(), 'items': items, 'total': total, 'paid': paid,
        'customerId': res['customerId'], 'customerName': res['customerName']};
    await Api.put('sales', sale['id'] as String, sale);
    if (total - paid > 0 && res['customerId'] != null) {
      final c = customers.firstWhere((c) => c['id'] == res['customerId']);
      c['balance'] = ((c['balance'] ?? 0) as num) + (total - paid);
      await Api.put('customers', c['id'], c);
    }
    for (final e in cart.entries) {
      final p = products.firstWhere((p) => p['id'] == e.key);
      if (p['stock'] != null) { p['stock'] = (p['stock'] as num) - e.value; await Api.put('products', p['id'], p); }
    }
    if (S.d['auto'] == true && (S.d['mac'] as String).isNotEmpty) {
      final e = await Printer.printLines(Printer.receipt(sale));
      if (e != null && mounted) toast(context, e);
    }
    cart.clear();
    if (mounted) toast(context, 'تم البيع');
    load();
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    final list = products.where((p) => (p['name'] as String).contains(q)).toList();
    return Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: TextField(onChanged: (v) => setState(() => q = v),
          decoration: const InputDecoration(hintText: 'بحث عن منتج', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()))),
      Expanded(
        child: list.isEmpty ? const Center(child: Text('أضف منتجات من تبويب المنتجات'))
            : GridView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: 1.5, crossAxisSpacing: 10, mainAxisSpacing: 10),
                itemCount: list.length,
                itemBuilder: (_, k) {
                  final p = list[k];
                  final n = cart[p['id']] ?? 0;
                  return Card(
                    color: n > 0 ? Theme.of(context).colorScheme.primaryContainer : null,
                    child: InkWell(
                      onTap: () => setState(() => cart[p['id']] = n + 1),
                      onLongPress: () => setState(() { if (n > 1) { cart[p['id']] = n - 1; } else { cart.remove(p['id']); } }),
                      child: Padding(padding: const EdgeInsets.all(10), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(p['name'], style: const TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                        Text(money(p['price'])),
                        if (n > 0) Text('× $n', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      ])),
                    ),
                  );
                }),
      ),
      if (cart.isNotEmpty)
        Container(
          padding: const EdgeInsets.all(12),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Row(children: [
            Expanded(child: Text('الإجمالي: ${money(total)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
            IconButton(onPressed: () => setState(cart.clear), icon: const Icon(Icons.delete_outline)),
            FilledButton(onPressed: checkout, child: const Text('إتمام البيع')),
          ]),
        ),
    ]);
  }
}

class PayDialog extends StatefulWidget {
  final num total;
  final List<Map<String, dynamic>> customers;
  const PayDialog({super.key, required this.total, required this.customers});
  @override
  State<PayDialog> createState() => _PayState();
}

class _PayState extends State<PayDialog> {
  late final TextEditingController paid = TextEditingController(text: widget.total.toString());
  String? cid;
  @override
  Widget build(BuildContext context) {
    final p = num.tryParse(paid.text) ?? 0;
    final debt = widget.total - p;
    return AlertDialog(
      title: Text('الإجمالي ${money(widget.total)}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: paid, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'المبلغ المدفوع')),
        if (debt > 0) ...[
          const SizedBox(height: 10),
          Text('المتبقي كدين: ${money(debt)}', style: const TextStyle(color: Colors.red)),
          DropdownButtonFormField<String>(
            value: cid, hint: const Text('اختر الزبون'),
            items: widget.customers.map((c) => DropdownMenuItem(value: c['id'] as String, child: Text(c['name']))).toList(),
            onChanged: (v) => setState(() => cid = v)),
          if (widget.customers.isEmpty) const Text('أضف زبوناً من تبويب الديون', style: TextStyle(fontSize: 12)),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(
          onPressed: (debt > 0 && cid == null) || p < 0 ? null : () {
            final c = cid == null ? null : widget.customers.firstWhere((c) => c['id'] == cid);
            Navigator.pop(context, {'paid': p > widget.total ? widget.total : p, 'customerId': cid, 'customerName': c?['name']});
          },
          child: const Text('تأكيد')),
      ],
    );
  }
}

// ---------------- المنتجات ----------------
class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key});
  @override
  State<ProductsPage> createState() => _ProductsState();
}

class _ProductsState extends State<ProductsPage> {
  List<Map<String, dynamic>> items = [];
  bool loading = true;
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try { items = await Api.list('products'); } catch (_) {}
    if (mounted) setState(() => loading = false);
  }
  Future<void> edit([Map<String, dynamic>? p]) async {
    final n = TextEditingController(text: p?['name']), pr = TextEditingController(text: p?['price']?.toString()), st = TextEditingController(text: p?['stock']?.toString());
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: Text(p == null ? 'منتج جديد' : 'تعديل منتج'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: n, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(controller: pr, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'السعر')),
        TextField(controller: st, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية بالمخزن (اختياري)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
      ]));
    if (ok != true || n.text.trim().isEmpty) return;
    final d = {'id': p?['id'] ?? newId(), 'name': n.text.trim(), 'price': num.tryParse(pr.text) ?? 0, 'stock': num.tryParse(st.text)};
    await Api.put('products', d['id'] as String, d);
    load();
  }
  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: FloatingActionButton(onPressed: () => edit(), child: const Icon(Icons.add)),
        body: loading ? const Center(child: CircularProgressIndicator())
            : items.isEmpty ? const Center(child: Text('لا توجد منتجات. اضغط + للإضافة'))
            : ListView(children: items.map((p) => ListTile(
                title: Text(p['name']),
                subtitle: Text('${money(p['price'])}${p['stock'] != null ? '   •   المخزون: ${p['stock']}' : ''}'),
                onTap: () => edit(p),
                trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async { await Api.del('products', p['id']); load(); }),
              )).toList()),
      );
}

// ---------------- الديون ----------------
class DebtsPage extends StatefulWidget {
  const DebtsPage({super.key});
  @override
  State<DebtsPage> createState() => _DebtsState();
}

class _DebtsState extends State<DebtsPage> {
  List<Map<String, dynamic>> items = [];
  bool loading = true;
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try { items = await Api.list('customers'); } catch (_) {}
    if (mounted) setState(() => loading = false);
  }
  Future<void> add() async {
    final n = TextEditingController(), p = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('زبون جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: n, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(controller: p, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'الهاتف (اختياري)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
      ]));
    if (ok != true || n.text.trim().isEmpty) return;
    final d = {'id': newId(), 'name': n.text.trim(), 'phone': p.text.trim(), 'balance': 0};
    await Api.put('customers', d['id'] as String, d);
    load();
  }
  Future<void> pay(Map<String, dynamic> c) async {
    final a = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: Text('تسديد - ${c['name']}'),
      content: TextField(controller: a, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'المبلغ (الدين ${money(c['balance'])})')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تسديد')),
      ]));
    final v = num.tryParse(a.text);
    if (ok != true || v == null || v <= 0) return;
    c['balance'] = ((c['balance'] as num) - v).clamp(0, double.infinity);
    await Api.put('customers', c['id'], c);
    await Api.put('payments', newId(), {'customerName': c['name'], 'amount': v, 'date': DateTime.now().toIso8601String()});
    load();
  }
  @override
  Widget build(BuildContext context) {
    final totalDebt = items.fold<num>(0, (s, c) => s + ((c['balance'] ?? 0) as num));
    return Scaffold(
      floatingActionButton: FloatingActionButton(onPressed: add, child: const Icon(Icons.person_add)),
      body: loading ? const Center(child: CircularProgressIndicator()) : Column(children: [
        Card(margin: const EdgeInsets.all(12), child: ListTile(title: const Text('إجمالي الديون'), trailing: Text(money(totalDebt), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.red)))),
        Expanded(child: items.isEmpty ? const Center(child: Text('لا يوجد زبائن'))
            : ListView(children: items.map((c) => ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person)),
                title: Text(c['name']),
                subtitle: Text(c['phone'] ?? ''),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(money(c['balance'] ?? 0), style: TextStyle(fontWeight: FontWeight.bold, color: (c['balance'] ?? 0) > 0 ? Colors.red : Colors.green)),
                  IconButton(icon: const Icon(Icons.payments_outlined), onPressed: () => pay(c)),
                  IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async { await Api.del('customers', c['id']); load(); }),
                ]),
              )).toList())),
      ]),
    );
  }
}

// ---------------- التقارير ----------------
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsState();
}

class _ReportsState extends State<ReportsPage> {
  List<Map<String, dynamic>> sales = [], customers = [];
  bool loading = true;
  int period = 0;
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try { sales = await Api.list('sales'); customers = await Api.list('customers'); } catch (_) {}
    if (mounted) setState(() => loading = false);
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    final n = DateTime.now();
    final from = [DateTime(n.year, n.month, n.day), n.subtract(const Duration(days: 7)), n.subtract(const Duration(days: 30)), DateTime(2000)][period];
    final list = sales.where((s) => DateTime.parse(s['date']).isAfter(from)).toList()..sort((a, b) => b['date'].compareTo(a['date']));
    num total = 0, paid = 0;
    final top = <String, num>{};
    for (final s in list) {
      total += s['total']; paid += s['paid'];
      for (final i in s['items']) { top[i['name']] = (top[i['name']] ?? 0) + i['qty']; }
    }
    final topList = top.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final allDebt = customers.fold<num>(0, (s, c) => s + ((c['balance'] ?? 0) as num));
    Widget stat(String t, String v, {Color? c}) => Expanded(child: Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          Text(t, style: const TextStyle(fontSize: 12)), const SizedBox(height: 4),
          Text(v, style: TextStyle(fontWeight: FontWeight.bold, color: c), textAlign: TextAlign.center)]))));
    return ListView(padding: const EdgeInsets.all(12), children: [
      Wrap(spacing: 8, children: [for (final e in ['اليوم', '7 أيام', '30 يوم', 'الكل'].asMap().entries)
        ChoiceChip(label: Text(e.value), selected: period == e.key, onSelected: (_) => setState(() => period = e.key))]),
      const SizedBox(height: 8),
      Row(children: [stat('المبيعات', money(total)), stat('المقبوض', money(paid), c: Colors.green)]),
      Row(children: [stat('ديون جديدة', money(total - paid), c: Colors.red), stat('عدد الفواتير', '${list.length}')]),
      Row(children: [stat('إجمالي الديون القائمة', money(allDebt), c: Colors.red)]),
      const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('الأكثر مبيعاً', style: TextStyle(fontWeight: FontWeight.bold))),
      ...topList.take(5).map((e) => ListTile(dense: true, title: Text(e.key), trailing: Text('${e.value}'))),
      const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('آخر الفواتير', style: TextStyle(fontWeight: FontWeight.bold))),
      ...list.take(30).map((s) => ListTile(
            dense: true,
            title: Text(money(s['total'])),
            subtitle: Text(DateFormat('yyyy/MM/dd HH:mm').format(DateTime.parse(s['date']))),
            trailing: IconButton(icon: const Icon(Icons.print), onPressed: () async {
              final e = await Printer.printLines(Printer.receipt(s));
              if (e != null && mounted) toast(context, e);
            }),
          )),
    ]);
  }
}

// ---------------- الإعدادات ----------------
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  late final store = TextEditingController(text: S.d['store']), cur = TextEditingController(text: S.d['currency']);
  Future<void> save() async {
    S.d['store'] = store.text; S.d['currency'] = cur.text;
    await Api.put('settings', 'main', S.d);
    if (mounted) toast(context, 'تم الحفظ');
  }
  Future<void> pick() async {
    if (!await Printer.perms()) { if (mounted) toast(context, 'يلزم السماح بأذونات البلوتوث'); return; }
    if (!await PrintBluetoothThermal.bluetoothEnabled) { if (mounted) toast(context, 'شغّل البلوتوث أولاً'); return; }
    final list = await PrintBluetoothThermal.pairedBluetooths;
    if (!mounted) return;
    showModalBottomSheet(context: context, builder: (_) => ListView(children: [
      const ListTile(title: Text('الأجهزة المقترنة (اقرن الطابعة من إعدادات الهاتف أولاً)')),
      if (list.isEmpty) const ListTile(title: Text('لا توجد أجهزة مقترنة')),
      ...list.map((b) => ListTile(
            leading: const Icon(Icons.print), title: Text(b.name), subtitle: Text(b.macAdress),
            onTap: () async {
              Navigator.pop(context);
              S.d['mac'] = b.macAdress; S.d['pname'] = b.name;
              final ok = await PrintBluetoothThermal.connect(macPrinterAddress: b.macAdress);
              await Api.put('settings', 'main', S.d);
              if (mounted) { setState(() {}); toast(context, ok ? 'تم الاتصال بـ ${b.name}' : 'تعذّر الاتصال'); }
            })),
    ]));
  }
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: store, decoration: const InputDecoration(labelText: 'اسم المتجر (يظهر بالفاتورة)', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: cur, decoration: const InputDecoration(labelText: 'رمز العملة', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton(onPressed: save, child: const Text('حفظ')),
        const Divider(height: 36),
        const Text('الطابعة الحرارية (بلوتوث)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        ListTile(leading: const Icon(Icons.bluetooth), title: Text((S.d['pname'] as String).isEmpty ? 'لم تُحدد طابعة' : S.d['pname']),
            trailing: TextButton(onPressed: pick, child: const Text('اختيار'))),
        DropdownButtonFormField<int>(
          value: S.d['paper'], decoration: const InputDecoration(labelText: 'عرض الورق'),
          items: const [DropdownMenuItem(value: 58, child: Text('58 مم')), DropdownMenuItem(value: 80, child: Text('80 مم'))],
          onChanged: (v) { setState(() => S.d['paper'] = v); Api.put('settings', 'main', S.d); }),
        SwitchListTile(title: const Text('طباعة تلقائية بعد البيع'), value: S.d['auto'] == true,
            onChanged: (v) { setState(() => S.d['auto'] = v); Api.put('settings', 'main', S.d); }),
        OutlinedButton.icon(icon: const Icon(Icons.receipt_long), label: const Text('طباعة تجريبية'), onPressed: () async {
          final e = await Printer.printLines([S.d['store'], 'طباعة تجريبية', 'الطابعة تعمل بنجاح ✓']);
          if (e != null && mounted) toast(context, e);
        }),
        const Divider(height: 36),
        OutlinedButton.icon(icon: const Icon(Icons.logout), label: const Text('تسجيل الخروج'), onPressed: Api.logout),
      ]);
}
