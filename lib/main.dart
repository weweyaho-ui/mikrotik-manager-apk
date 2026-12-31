import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

const store = FlutterSecureStorage();

/// أوامر تجهيز الراوتر، تُنفذ عبر SSH ويمكن تكرارها بأمان
const setupCommands = [
  r':if ([:len [/file find name~"before-app"]] = 0) do={/system backup save name=before-app}',
  r':if ([:len [/certificate find name=web]] = 0) do={/certificate add name=web common-name=router days-valid=3650 key-usage=digital-signature,key-encipherment,tls-server; /certificate sign web; :delay 3s}',
  r'/ip service set www-ssl certificate=web port=443 disabled=no',
  r':if ([:len [/ip firewall filter find comment=app]] = 0) do={:local r [/ip firewall filter find where !dynamic]; /ip firewall filter add chain=forward src-address-list=blocked action=drop comment=app; :if ([:len $r] > 0) do={/ip firewall filter move [find comment=app] ($r->0)}}',
  r'/ip firewall filter disable [find action=fasttrack-connection]',
];

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0F766E)),
      builder: (_, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const Login(),
    ));

class Mikrotik {
  final String host, port, user, pass;
  String? pin; // بصمة شهادة الراوتر، تُحفظ عند أول اتصال
  late final IOClient client;
  Mikrotik(this.host, this.port, this.user, this.pass, this.pin) {
    client = IOClient(HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (cert, _, __) {
        final f = base64Encode(cert.sha1);
        pin ??= f;
        return pin == f;
      });
  }

  Future<dynamic> call(String method, String path, [Map? body]) async {
    final req = http.Request(method, Uri.parse('https://$host:$port/rest/$path'));
    req.headers['authorization'] =
        'Basic ${base64Encode(utf8.encode('$user:$pass'))}';
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 15)));
    final data = res.bodyBytes.isEmpty
        ? null
        : jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (res.statusCode >= 400) {
      throw data is Map
          ? (data['detail'] ?? data['message'])
          : 'HTTP ${res.statusCode}';
    }
    return data;
  }
}

void toast(BuildContext c, Object m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text('$m')));

/// تأكيد، أو إدخال نص إذا مُررت قيمة initial
Future<String?> ask(BuildContext c, String title, {String? initial}) {
  final t = TextEditingController(text: initial);
  return showDialog<String>(
      context: c,
      builder: (d) => AlertDialog(
            title: Text(title),
            content: initial == null
                ? null
                : TextField(controller: t, textDirection: TextDirection.ltr),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
              FilledButton(
                  onPressed: () => Navigator.pop(d, t.text),
                  child: const Text('تأكيد')),
            ],
          ));
}

Widget field(TextEditingController c, String label, {bool secret = false}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
          controller: c,
          obscureText: secret,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder())),
    );

String size(Object? v) {
  var b = double.tryParse('$v') ?? 0;
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var i = 0;
  while (b >= 1024 && i < 4) {
    b /= 1024;
    i++;
  }
  return '${b.toStringAsFixed(1)} ${u[i]}';
}

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final host = TextEditingController(),
      port = TextEditingController(text: '443'),
      user = TextEditingController(),
      pass = TextEditingController();
  bool busy = false;

  @override
  void initState() {
    super.initState();
    store.readAll().then((s) {
      host.text = s['host'] ?? '';
      port.text = s['port'] ?? '443';
      user.text = s['user'] ?? '';
      pass.text = s['pass'] ?? '';
    });
  }

  Future<void> setup() async {
    final ok = await ask(context,
        'سيأخذ التطبيق نسخة احتياطية، ثم يفعّل HTTPS ويضيف قاعدة الحظر ويعطّل FastTrack (يزيد حمل المعالج). متابعة؟');
    if (ok == null || !mounted) return;
    setState(() => busy = true);
    SSHClient? ssh;
    var done = false;
    try {
      final h = host.text.trim().split(':').first;
      final client = ssh = SSHClient(
          await SSHSocket.connect(h, 22, timeout: const Duration(seconds: 8)),
          username: user.text,
          onPasswordRequest: () => pass.text);
      Future<String> sh(String c) async => utf8
          .decode(await client.run(c).timeout(const Duration(seconds: 40)),
              allowMalformed: true)
          .trim();
      final version = await sh(':put [/system resource get version]');
      if (version.startsWith('6')) throw 'يلزم RouterOS 7، والموجود $version';
      for (final c in setupCommands) {
        final out = await sh(c);
        if (RegExp('failure|error|bad command|expected|not enough|input does not')
            .hasMatch(out)) {
          throw out;
        }
      }
      port.text = '443';
      done = true;
    } catch (e) {
      if (mounted) toast(context, 'فشل التجهيز: $e');
    }
    ssh?.close();
    if (!mounted) return;
    setState(() => busy = false);
    if (done) await connect();
  }

  Future<void> connect() async {
    setState(() => busy = true);
    try {
      // يقبل عنوان WinBox مثل 192.168.88.1:8291 ويتجاهل منفذ WinBox
      final h = host.text.trim().split(':').first;
      final key = 'pin:$h:${port.text}';
      final m = Mikrotik(
          h, port.text.trim(), user.text, pass.text, await store.read(key: key));
      await m.call('GET', 'system/resource');
      final saved = {
        'host': host.text,
        'port': port.text,
        'user': user.text,
        'pass': pass.text,
        if (m.pin != null) key: m.pin!,
      };
      for (final e in saved.entries) {
        await store.write(key: e.key, value: e.value);
      }
      if (mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => Home(m)));
      }
    } catch (e) {
      if (mounted) toast(context, 'فشل الاتصال: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الاتصال بالراوتر')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          field(host, 'عنوان WinBox (IP أو الرابط)'),
          field(port, 'منفذ HTTPS'),
          field(user, 'اسم المستخدم'),
          field(pass, 'كلمة المرور', secret: true),
          FilledButton(
              onPressed: busy ? null : connect,
              child: Text(busy ? 'انتظر…' : 'اتصال')),
          OutlinedButton(
              onPressed: busy ? null : setup,
              child: const Text('تجهيز الراوتر (أول مرة)')),
        ]),
      );
}

class Home extends StatefulWidget {
  final Mikrotik m;
  const Home(this.m, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  String wan = 'ether1', output = '';
  String? error;
  Map res = {};
  List ifaces = [], leases = [], queues = [], blocked = [];
  final down = <double>[], up = <double>[];
  final cmd = TextEditingController();
  Timer? timer;
  bool loading = false;
  Mikrotik get m => widget.m;

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void push(List<double> list, Object? v) {
    list.add(double.tryParse('$v') ?? 0);
    if (list.length > 60) list.removeAt(0);
  }

  Future<void> load() async {
    if (loading) return;
    loading = true;
    try {
      if (tab == 0 || tab == 2) ifaces = await m.call('GET', 'interface');
      if (tab == 0) {
        res = await m.call('GET', 'system/resource');
        if (!ifaces.any((i) => i['name'] == wan)) wan = ifaces.first['name'];
        final t = (await m.call('POST', 'interface/monitor-traffic',
                {'interface': wan, 'once': ''}))
            .first;
        push(down, t['rx-bits-per-second']);
        push(up, t['tx-bits-per-second']);
      } else if (tab == 1) {
        leases = await m.call('GET', 'ip/dhcp-server/lease');
        queues = await m.call('GET', 'queue/simple');
        blocked = await m.call('GET', 'ip/firewall/address-list?list=blocked');
      }
      error = null;
    } catch (e) {
      error = '$e';
    }
    loading = false;
    if (mounted) setState(() {});
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) toast(context, e);
    }
    await load();
  }

  Future<void> makeStatic(Map d) async {
    if (d['dynamic'] == 'true') {
      await m.call('POST', 'ip/dhcp-server/lease/make-static', {'.id': d['.id']});
    }
  }

  Future<void> limit(Map d, Map? q) async {
    final v = await ask(context, 'السرعة رفع/تنزيل (0/0 للمراقبة فقط)',
        initial: q?['max-limit'] ?? '2M/5M');
    if (v == null) return;
    await run(() async {
      await makeStatic(d);
      if (q != null) {
        await m.call('PATCH', 'queue/simple/${q['.id']}', {'max-limit': v});
      } else {
        await m.call('PUT', 'queue/simple', {
          'name': 'app-${d['address']}',
          'target': '${d['address']}/32',
          'max-limit': v
        });
      }
    });
  }

  Widget device(Map d) {
    final ip = d['address'];
    final q = queues.where((x) => x['name'] == 'app-$ip').firstOrNull as Map?;
    final b = blocked.where((x) => x['address'] == ip).firstOrNull as Map?;
    final used = '${q?['bytes'] ?? ''}'.split('/');
    return ListTile(
      title: Text(d['host-name'] ?? d['comment'] ?? d['mac-address'] ?? ip),
      subtitle: Text(used.length == 2
          ? '$ip\nتنزيل ${size(used[1])}، رفع ${size(used[0])}'
          : '$ip'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            tooltip: 'تحديد السرعة',
            icon: const Icon(Icons.speed),
            onPressed: () => limit(d, q)),
        IconButton(
            tooltip: b == null ? 'حظر' : 'إلغاء الحظر',
            icon: Icon(Icons.block, color: b == null ? null : Colors.red),
            onPressed: () => run(() async {
                  if (b != null) {
                    await m.call(
                        'DELETE', 'ip/firewall/address-list/${b['.id']}');
                  } else {
                    await makeStatic(d);
                    await m.call('PUT', 'ip/firewall/address-list',
                        {'list': 'blocked', 'address': ip});
                  }
                })),
      ]),
    );
  }

  List<Widget> monitor() => [
        ListTile(
            title: Text('${res['board-name'] ?? ''} ${res['version'] ?? ''}'),
            subtitle: Text(
                'المعالج ${res['cpu-load'] ?? '-'}%، الذاكرة الحرة ${size(res['free-memory'])}\nمدة التشغيل ${res['uptime'] ?? '-'}')),
        if (ifaces.any((i) => i['name'] == wan))
          DropdownButton<String>(
              isExpanded: true,
              value: wan,
              items: [
                for (final i in ifaces)
                  DropdownMenuItem(
                      value: '${i['name']}', child: Text('${i['name']}'))
              ],
              onChanged: (v) => setState(() {
                    wan = v!;
                    down.clear();
                    up.clear();
                  })),
        if (down.isNotEmpty) ...[
          Text('تنزيل ${(down.last / 1e6).toStringAsFixed(2)} Mbps',
              style: const TextStyle(fontSize: 28, color: Colors.teal)),
          Text('رفع ${(up.last / 1e6).toStringAsFixed(2)} Mbps',
              style: const TextStyle(fontSize: 20, color: Colors.orange)),
          SizedBox(height: 150, child: CustomPaint(painter: Chart(down, up))),
        ],
        for (final i in ifaces)
          ListTile(
              dense: true,
              title: Text('${i['name']}'),
              subtitle: Text(
                  'استقبال ${size(i['rx-byte'])}، إرسال ${size(i['tx-byte'])}')),
        OutlinedButton(
            onPressed: () async {
              if (await ask(context, 'إعادة تشغيل الراوتر؟') != null) {
                await run(() => m.call('POST', 'system/reboot'));
              }
            },
            child: const Text('إعادة تشغيل الراوتر')),
      ];

  List<Widget> ports() => [
        for (final i in ifaces)
          SwitchListTile(
              title: Text('${i['name']}'),
              subtitle: Text(i['running'] == 'true' ? 'متصل' : 'غير متصل'),
              value: i['disabled'] != 'true',
              onChanged: (on) async {
                if (await ask(context,
                        '${on ? 'تفعيل' : 'تعطيل'} ${i['name']}؟ قد ينقطع اتصالك') !=
                    null) {
                  await run(() => m.call('PATCH', 'interface/${i['.id']}',
                      {'disabled': on ? 'false' : 'true'}));
                }
              }),
      ];

  List<Widget> terminal() => [
        field(cmd, 'أمر RouterOS مثل /ip address print'),
        FilledButton(
            onPressed: () => run(() async {
                  final r = await m.call(
                      'POST', 'execute', {'script': cmd.text, 'as-string': ''});
                  output = '${r is Map ? r['ret'] ?? 'تم' : r}';
                }),
            child: const Text('تنفيذ')),
        SelectableText(output,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إدارة الشبكة')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
          ...switch (tab) {
            0 => monitor(),
            1 => [for (final d in leases) device(d)],
            2 => ports(),
            _ => terminal(),
          }
        ]),
        bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) {
              setState(() => tab = i);
              load();
            },
            destinations: const [
              NavigationDestination(
                  icon: Icon(Icons.monitor_heart), label: 'المراقبة'),
              NavigationDestination(icon: Icon(Icons.devices), label: 'الأجهزة'),
              NavigationDestination(icon: Icon(Icons.lan), label: 'المنافذ'),
              NavigationDestination(icon: Icon(Icons.terminal), label: 'الأوامر'),
            ]),
      );
}

class Chart extends CustomPainter {
  final List<double> down, up;
  Chart(this.down, this.up);

  @override
  void paint(Canvas canvas, Size s) {
    final top = [...down, ...up, 1.0].reduce(max);
    for (final (data, color) in [(down, Colors.teal), (up, Colors.orange)]) {
      final p = Path();
      for (var i = 0; i < data.length; i++) {
        final x = s.width * i / 59, y = s.height * (1 - data[i] / top);
        i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
      }
      canvas.drawPath(
          p,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(Chart old) => true;
}
