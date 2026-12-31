# إدارة الراوتر — MikroTik Manager (RouterOS 7)

تطبيق أندرويد مبني بـ Flutter لإدارة راوتر MikroTik عبر واجهة RouterOS 7 REST API الآمنة (HTTPS).

## التحميل

**رابط تحميل مباشر لملف APK — الإصدار v1.1.0:**
https://raw.githubusercontent.com/weweyaho-ui/mikrotik-manager-apk/main/MikroTikManager-v1.1.0.apk

صفحة الإصدارات:
https://github.com/weweyaho-ui/mikrotik-manager-apk/releases/latest

- **الملف:** `MikroTikManager-v1.1.0.apk`
- **معرّف الحزمة:** `com.mikrotik.manager.mikrotik_app`
- **الدعم:** Android 7.0+ (`minSdk 24`) — نسخة شاملة (`arm64-v8a`, `armeabi-v7a`, `x86_64`)
- **التوقيع:** موقّع بمفتاح التطوير الافتراضي للتثبيت المباشر على الهاتف.

## المزايا

- **تجهيز تلقائي (جديد في v1.1.0):** زر **«تجهيز الراوتر (أول مرة)»** ينفذ خطوات إعداد RouterOS 7 تلقائياً عبر SSH (المنفذ `22`) ثم يتصل مباشرة عبر HTTPS.
- **المراقبة:** عرض موارد الراوتر (المعالج، الذاكرة الحرة، مدة التشغيل) ورسم حي لسرعة التنزيل والرفع لكل واجهة.
- **الأجهزة:** عرض أجهزة DHCP المتصلة مع تحديد السرعة عبر Simple Queues وحظر/إلغاء حظر الأجهزة.
- **المنافذ:** تفعيل أو تعطيل واجهات الراوتر.
- **الأوامر:** تنفيذ أوامر RouterOS مباشرة وعرض المخرجات.
- **تثبيت بصمة الشهادة (Certificate Pinning):** تُحفظ بصمة شهادة HTTPS للراوتر محلياً بشكل مشفّر (`flutter_secure_storage`) عند أول اتصال.

## إعداد الراوتر (RouterOS 7)

زر **«تجهيز الراوتر (أول مرة)»** في التطبيق ينفّذ القسم 1 تلقائياً عبر SSH (المنفذ `22`). أو يمكنك تنفيذه يدوياً:

### 1. في WinBox ← New Terminal

خذ نسخة احتياطية أولاً:

```routeros
/system backup save name=before-app
```

ثم أنشئ شهادة وفعل خدمة `www-ssl` وأنشئ مستخدماً للتطبيق:

```routeros
/certificate add name=web common-name=router days-valid=3650 key-usage=digital-signature,key-encipherment,tls-server
/certificate sign web
/ip service set www-ssl certificate=web disabled=no
/user add name=app group=full password="ضع-كلمة-مرور-قوية"
```

ليعمل الحظر وحساب استهلاك كل جهاز:

```routeros
/ip firewall filter disable [find action=fasttrack-connection]
/ip firewall filter add chain=forward src-address-list=blocked action=drop comment=app place-before=[:pick [find where !dynamic] 0]
```

> تعطيل FastTrack يرفع استهلاك المعالج قليلاً.

### 2. الاتصال

- **داخل الشبكة:** اكتب نفس عنوان IP الذي تستخدمه في WinBox (وليس عنوان MAC).
- **من خارج الشبكة:** استخدم VPN مثل Back To Home أو WireGuard، ولا تفتح المنفذ `443` أو `8291` للإنترنت مباشرة.
- **عند تغيير شهادة الراوتر:** امسح بيانات التطبيق ثم اتصل من جديد.

## البناء من المصدر

```bash
flutter pub get
flutter build apk --release
```
