# PROJECT_CONTEXT — zte Messi

> وثيقة سياق للمطوّرين والوكلاء. كُتبت بعد دمج 0.8.8 في `main`
> (merge commit `2753639`، PR #3، وسم `v0.8.8`) لتكون نقطة الانطلاق
> لفرع `feature/gaming-ping`. لا تصف ميزات غير منفّذة كأنها تعمل؛
> قسم «Gaming» يفرّق صراحة بين الموجود والمقترح.

## ما هو المشروع

- تطبيق iPhone أصلي (SwiftUI) للتحكم براوتر **ZTE MC801A** عبر واجهة
  HTTP المحلية (goform)، دون Safari أو WebView.
- الفيرموير المرجعي الذي بُني عليه البروتوكول: `BD_UKH3GMC801AV1.0.0B15`،
  وملف `service.js` من واجهة ذلك الراوتر هو المرجع الحاسم لصيغ الأوامر.
  لا تُستنتج صيغة أمر من الويب إذا كان المرجع يحسمها، ولا يُعرض أمر
  غير مُعلن في واجهة الجهاز المتصل كأنه يعمل.
- الإصدار الحالي في `main`: **0.8.8 (Build 33)** — في `ZTEControl/Info.plist`
  (`CFBundleShortVersionString` / `CFBundleVersion`). فرع
  `feature/gaming-ping` (PR مسودة #4) يضيف Gaming Ping/Servers/Speedtest
  دون رفع رقم الإصدار بعد؛ لا بناء ولا merge ولا Release قبل تجربة المستخدم.
- iOS 16 فأحدث، iPhone فقط (`TARGETED_DEVICE_FAMILY = 1`)، عمودي فقط،
  واجهة عربية RTL داكنة مفروضة (`preferredColorScheme(.dark)` +
  `layoutDirection .rightToLeft` في `ZTEControlApp`).
- Bundle ID: `com.nasser.ztecontrol`. لا توجد أي مكتبات خارجية:
  لا Swift Package ولا CocoaPods؛ الاعتماد كله على أطر Apple
  (SwiftUI, Foundation, Network, CryptoKit, Security, Charts, Combine, Darwin).

## خريطة الملفات (45 ملفًا متعقَّبًا على فرع gaming-ping)

### التطبيق — `ZTEControl/` (15 ملف Swift، ~10,400 سطر)

| الملف | الأسطر | الدور |
|---|---|---|
| `ZTEControlApp.swift` | 1463 | نقطة الدخول `@main`، `WiFiPathObserver`، `ContentView` (4 تبويبات + شريط عائم)، `ServicesView`، `SpeedServiceView`، `BandView`، `ProfileEditor` |
| `Profiles.swift` | 1701 | `RouterStore` (حالة التطبيق كلها)، `Credentials` (Keychain)، `RouterProfile`، `WiFiObservation`، منطق الاتصال/الاستطلاع/الاسترداد/القياس |
| `RouterAPI.swift` | 1222 | `actor RouterAPI` (النقل والجلسة)، `RouterProtocol` (الأقنعة والتوقيع)، `RadioSnapshot` (تفسير القراءة)، `LocalOnlyDelegate` |
| `AdvancedModels.swift` | 1471 | نماذج الراديو/الجوار/القدرات (`RouterCapabilities` ومحلّل واجهة الفيرموير)، `NetworkMode`، `DNSSetting`، `ProbeSummary`، `AdvancedCommand`، التشخيص |
| `AdvancedView.swift` | 664 | شاشات DNS/APN/الوضع/قفل الخلية/التحكم/السجل، `TrafficCard` |
| `DashboardView.swift` | 735 | الرئيسية: حالة، وضع شبكة، شبكتا قفل 4G/5G، نشطة، عدّادات، روابط سريعة |
| `MessiDesign.swift` | 482 | رموز التصميم (ألوان/بطاقات/عدّادات/شرائح/نافذة تأكيد التطبيق) — طبقة بصرية فقط |
| `RadioViews.swift` | ~760 | الخلايا/المجاورة، توجيه الأنتينا، `SpeedView` (يضم `GamingHubView`) |
| `Measurements.swift` | 333 | `MeasuredCell`، `CellLog`، `GameContext`، `GameRecord`، `PreviousSettings` |
| `NetworkProbe.swift` | ~330 | محرك القياس: ICMP echo وTCP handshake وUDP DNS وUDP Beacon إلى وجهة كتالوج، حلّ DNS موقوت مع حارس عنوان عام، إلغاء يقاطع الانتظار |
| `GamingModels.swift` | 345 | كتالوج الألعاب العشر والمدن الثماني من `GameServers.json`، أنواع الوجهات ووسم التقدير، محلّل Valve SDR، حزم Beacon، ترتيب الاكتشاف، التشخيص، حارس IPv4 العام، مساعدات Cloudflare، `SpeedRecord` بـIdle/Loaded |
| `GamingEngine.swift` | 343 | `GamingStore`: قياس 30 عينة، اكتشاف سيرفرات مرتّب، جلب Relay حيًا، Speedtest Cloudflare بـIdle/Loaded قابل للإلغاء، سجل سرعة لكل راوتر |
| `GamingViews.swift` | 451 | واجهات Gaming Ping وServers وSpeedtest بتصميم 0.8.8: إحصاءات كاملة، رسوم عينات وسجل، إفصاح مصدر |
| `DashboardEvidence.swift` | 42 | `MessiTab` + تجميع أدلة الرئيسية (منها آخر قياس Ping) |
| `UIToolkitPreviews.swift` | 59 | معاينات SwiftUI فقط |

إضافة إلى `Info.plist` و`Assets.xcassets` (أيقونة واحدة 1024).

### الاختبارات والبناء

- `Tests/` — فحوص Swift تُترجم بـ`swiftc` على macOS
  (`ProtocolChecks` 142، `TransportChecks` 1533، `AdvancedChecks` 1262 سطرًا؛
  ~532 `precondition`)، وبوابات Python ثابتة (`verify_project`,
  `verify_review`, `verify_ui_toolkit`, `verify_advanced`,
  `verify_quality_tools`, `verify_ipa`, `ui_snapshots`, `artifact_path`)،
  و`diagnostic_mock_test.cjs`، و`ui-snapshot-baseline.json` (10 لقطات).
- `UITests/RouterUITests.swift` — 23 اختبار واجهة على محاكي بفيكسشرز
  دون راوتر حي. العدد مثبّت في `verify_review.py`؛ أي اختبار جديد
  يتطلب تحديث التثبيت بوعي.
- `Tests/build.sh` — بوابة البناء الوحيدة: `--static-only` (بوابات
  Python + node)، ثم فحوص Swift، ثم `xcodebuild` Release غير موقّع
  وتغليف IPA مراجعة والتحقق منه (`verify_ipa.py`).
- `.github/workflows/build-ios.yml` — تشغيل يدوي فقط
  (`workflow_dispatch`)، صلاحية `contents: read`: مهمة `checks` على
  Ubuntu ثم `build` على `macos-26` (فحوص بروتوكول + بناء IPA +
  اختبارات واجهة + لقطات). لا بناء عند الدفع، ولا نشر تلقائي.
- `Diagnostics/Router_ReadOnly_Diagnostic.js` — سكربت تشخيص قراءة فقط
  يُلصق يدويًا في Console متصفح متصل بالراوتر؛ لا يُصدّر أسرارًا.
- `docs/superpowers/plans/` — خطة قديمة (2026-12-26)، مرجع تاريخي.
- لا يوجد ملف `LICENSE` رغم أن المستودع عام (انظر KNOWN_ISSUES).

## البنية وإدارة الحالة

- نمط واحد مركزي: `@MainActor final class RouterStore: ObservableObject`
  في `Profiles.swift` يملك كل الحالة المنشورة (`@Published`): الملفات،
  الاتصال، `fields`/`details` (قاموسا goform الخامان)، القدرات،
  الجوار، حركة البيانات، تاريخ الإشارة، قياسات الألعاب، رسائل النتائج،
  والتبويب الحالي. الشاشات `@ObservedObject` تقرأ منه وتستدعي دواله؛
  لا توجد طبقة ViewModel لكل شاشة ولا حقن تبعيات.
- `ContentView` يملك `RouterStore` و`WiFiPathObserver` بـ`@StateObject`.
  التبويبات أربعة (`MessiTab`: الرئيسية/الخلايا/خدمات/الإعدادات) بشريط
  عائم مخصص فوق `TabView` مخفي الشريط النظامي.
- التزامن: `RouterAPI` هو `actor` يسرّب كل طلبات الراوتر (اتصال واحد
  لكل مضيف) لأن الفيرموير أحادي الجلسة ويدوّر `stok`. حماية السباقات
  في `RouterStore` تعتمد على `epoch` (يتغير مع كل اتصال/انقطاع)
  وعدّادات جيل للقياس والمسح، وحرّاس حداثة (قراءة ≤ 10 ثوانٍ).
- الاستطلاع في المقدمة كل 3 ثوانٍ ويتباطأ عند الفشل (`retryDelay`
  ‏3/3/5/10/15). الخلفية توقف الاستطلاع والقياسات.
- التخزين المحلي:
  - كلمة مرور الإدارة في **Keychain** فقط
    (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`، غير متزامنة).
  - `UserDefaults`: ملفات الراوتر (`savedRouters.v1` — اسم وعنوان فقط)،
    سجل قياسات الألعاب لكل ملف (`gaming.v1.<UUID>`، آخر 50، بحقول وصفية
    اختيارية متوافقة مع السجلات القديمة)، سجل السرعة لكل ملف
    (`speedtest.v1.<UUID>`، آخر 50، دون IP العميل)،
    المفضلة (`favoriteLTE/NR` و`jointFavorite*`)، وضع العرض المحترف.
  - الجلسة (`stok`) وبيانات الاعتماد أثناء الاسترداد في الذاكرة فقط.
  - لا تسجيل (logging) في كود التطبيق إطلاقًا؛ التشخيص القابل للمشاركة
    يحمل نوع العملية ووقتها ونتيجتها فقط.

## اتصال ZTE MC801A (البروتوكول كما هو منفّذ)

- العنوان IPv4 خاص فقط (10/8، 172.16/12، 192.168/16)؛ يُرفض غيره.
  HTTP محلي غير مشفّر بطبيعة الفيرموير؛ ATS مقصور على
  `NSAllowsLocalNetworking` دون أي استثناءات أخرى.
- النقل: `URLSession` مؤقتة (ephemeral)، `allowsCellularAccess = false`،
  بلا كاش ولا تخزين كوكيز، مهلة طلب 6 ثوانٍ/مورد 12، ورفض كل إعادة
  توجيه (`LocalOnlyDelegate`) حتى لا تتسرب بيانات الجلسة.
- القراءة GET على `goform/goform_get_cmd_process` مع كاسر كاش `_=<ms>`؛
  الكتابة POST على `goform/goform_set_cmd_process` مع `Referer` وكوكي
  `stok` المُدار يدويًا في الذاكرة.
- تسجيل الدخول: قراءة تحدي `LD` ثم POST `LOGIN` بكلمة مرور مجزأة
  `SHA256(SHA256(password) + LD)`؛ النتيجة `4` نجاح، `2` جلسة مكررة،
  `3` كلمة خاطئة، `5` قفل — والأخيرة كلها توقف إعادة الدخول التلقائية.
- توقيع الكتابة `AD = MD5(MD5(wa_inner_version + cr_version) + RD)`
  دائمًا على هذا الفيرموير (لا SHA256)؛ `RD` يُقرأ منفصلًا قبل الإرسال
  مباشرة. `loginfo` قيمته `ok` أثناء حياة الجلسة، ويُتسامح مع ثلاث
  قراءات مخالفة متتالية قبل إسقاط الجلسة محاكاةً لواجهة الراوتر.
- هوية الجهاز تُثبّت عند الدخول (طراز MC801A + إصدارات) وتُقارن عند
  كل كتابة واسترداد؛ اختلاف حقل حاضر = جهاز مختلف = فصل دون إعادة دخول.
- الأوامر المنفّذة: `BAND_SELECT` (4G)، `WAN_PERFORM_NR5G_BAND_LOCK` (5G)،
  `SET_BEARER_PREFERENCE` (وضع الشبكة)، `LTE_LOCK_CELL_SET`،
  `NR5G_LOCK_CELL_SET`، `ROUTER_DNS_SETTING`، `CONNECT/DISCONNECT_NETWORK`،
  `OPERATION_MODE` (الجسر)، `REBOOT_DEVICE`، `LOGOUT` (أفضل جهد).
- **بوابة القدرات**: قبل تفعيل أي كتابة متقدمة يقرأ التطبيق نصوص
  واجهة الفيرموير نفسه (`service.js` ووحداته و`config.js`) قراءة فقط
  ويحلّلها (`RouterCapabilities.from`)؛ الأمر غير المُعلن بصيغته
  المعروفة يبقى محجوبًا وموسومًا «غير مؤكد في هذا الفيرموير».
  الترددات تُقبل أيضًا بدليل القناع المبلّغ من الجهاز نفسه.
  كل كتابة تتطلب تأكيدًا صريحًا وقراءة حديثة، وتُراجع بالقراءة اللاحقة؛
  قبول الطلب وحده لا يُعرض كنجاح، ولا يُعاد إرسال أمر تلقائيًا.
- اكتشاف Wi-Fi: يكفي وجود واجهة Wi-Fi بعنوان IPv4 خاص لمحاولة الاتصال
  المحلي؛ لا يُشترط إنترنت ولا بوابة. بيانات المسار في الذاكرة فقط
  ولا تثبت هوية الراوتر.

## التصميم

- هوية 0.8.8: لوحة داكنة زرقاء شبه سوداء (`MessiDesign.canvas`)،
  بطاقات متوهجة الحدود بلون لكل قسم، أخضر مريمي للأساسي/4G وسماوي
  لـ5G، كهرماني للتحذير وأحمر للمدمّر فقط. الألوان قيم sRGB ثابتة
  تتحقق بوابة `verify_ui_toolkit.py` من تباينها.
- الرئيسية لوحة واحدة: حالة ومشغّل، مبدّل وضع شبكة، شبكتا قفل
  ترددات 4G/5G مع زر تطبيق يفتح نافذة تأكيد تعرض المختار من الجيلين،
  ترددات نشطة، عدّادات دائرية (RSRP/SINR/RSRQ/RSSI)، روابط سريعة،
  ووضعا عرض مبسّط/محترف.
- «خدمات» تجمع 11 خدمة + إعادة تشغيل في ثلاث مجموعات (الشبكة /
  الفحص والقياس / التحكم المتقدم) مع شارة حالة وحجب صادق لكل خدمة.
- إمكانية الوصول جزء من البوابات: لمس ≥ 44pt، Dynamic Type، VoiceOver
  (إعلانات نتائج العمليات)، RTL كامل، ومعرّفات وصول تتحقق البوابة من
  وجودها في المصدر لكل اختبار واجهة.

## Gaming Ping / Servers / Speedtest — المنفّذ على فرع feature/gaming-ping

### حقائق البحث الملزمة (متحقق منها 2027-01-01)

- لا سيرفرات Speedtest عامة قابلة للدمج قانونيًا في المدن الثماني:
  Ookla بترخيص مانع، وFast.com بلا API. لا يُدّعى أيٌّ منهما داخل التطبيق؛
  رابط Fast.com الخارجي باقٍ في بطاقة الحركة موسومًا «خارجي».
- Cloudflare Anycast يجيب من أقرب PoP ولا يستهدف مدينة منفردة.
  PoP موجود في الدمام والرياض وجدة والمنامة ودبي والدوحة ومدينة الكويت،
  ولا PoP في أبوظبي. المدينة الفعلية تُقرأ من `cdn-cgi/trace` (`colo`)
  وتُعرض؛ IP العميل في الرد لا يُحفظ أبدًا.
- M-Lab NDT7 مفتوح بأقرب سيرفر مع إفصاح نشر النتائج؛ لم يُنفَّذ بعد،
  فلا يُذكر كمصدر قياس حالي.
- منهجية فقط دون نسخ كود أو خوادم طرف ثالث: Cloudflare speedtest
  (MIT فكريًا/خوارزميًا)، LagLens ‏(MIT إحصاءات/تشخيص)، تصميم UDP
  echo من net_meter/ultra_ping ‏(MIT). FAST/Ookla/GamePingTest
  وLatencyScope (بلا ترخيص) أفكار فقط؛ لا خوادم Netflix/Ookla.
- قائمة الألعاب العشر بترتيب المستخدم: Valorant، CS2، PUBG،
  Fortnite، Apex Legends، Call of Duty، Overwatch 2، Rainbow Six
  Siege، League of Legends، Rocket League (Apex بدل Dota 2).
- Fortnite: ثلاث نقاط ICMP رسمية `ping-bah` (البحرين) و`ping-mum`
  (مومباي) و`ping-il` (إسرائيل) على `ds.on.epicgames.com`؛ نقطة
  اختبار لا خادم مباراة بالضرورة، واللعب UDP.
- CS2: عناوين Valve Relay تُجلب حيًا من `GetSDRConfig` (appid 730)،
  دبي (`dxb`) والفجيرة (`fuj`) حتى عنوانين لكل موقع (4 عناوين)،
  موسومة «Relay — ليس خادم مباراة» ولا تُخزَّن. القياس ICMP إلى
  عنوان الـRelay؛ قد لا يردّ، فتظهر النتيجة فقدًا صادقًا.
- Apex: ‏UDP Beacon رسمي من Amazon GameLift في البحرين
  `gamelift-ping.me-south-1.api.aws:7770`؛ صدى حرفي للحمولة
  (غير فارغة، أقل من 300 بايت)، حد معدل 3 معاملات/ثانية لكل
  IP+منفذ ففاصل العينات 400ms. يقيس منطقة الاستضافة لا مباراة بعينها.
- Siege: ‏UDP Beacon رسمي من Microsoft PlayFab QoS في Azure UAE
  North ‏`mpsqosprod.uaenorth.cloudapp.azure.com:3075`؛ تبدأ الرسالة
  بـ`0xFFFF` ويرد بقلب أول بايتين إلى `0x0000` ونسخ الباقي.
- Valorant وPUBG وCall of Duty وOverwatch 2 وLeague of Legends
  وRocket League: لا وجهة موثوقة منشورة، فتُعرض «تقدير منطقة —
  ليس سيرفر اللعبة» مقيسًا إلى أقرب نقطة Cloudflare (`1.1.1.1`)،
  ولا تدخل ترتيب الاكتشاف.

### ما نُفّذ

- **قاعدة وجهات موثقة** `ZTEControl/GameServers.json`: مورد داخل
  حزمة التطبيق مسجّل في `project.pbxproj` (قسم Resources)،
  schemaVersion 1، 13 سجلًا للألعاب العشر بمنطقة/مدينة وhostname
  وبروتوكول/منفذ ومصدر ورابط وتاريخ تحقق 2027-01-01 ونوع سيرفر
  وقابلية قياس وملاحظة. `host=null` يعني لا وجهة موثوقة أو عنوانًا
  حيًا فقط (CS2). الكتالوج يقرأ JSON عند توفره ويرجع لجدول احتياطي
  مطابق في `GamingModels.swift`؛ بوابة `verify_advanced.py` تتحقق
  من المخطط وتطابق المعرفات والمضيفين وتسجيل المورد وغياب
  Dota/Ookla/Netflix. لا ملف Swift جديد.
- **المحرك** (`NetworkProbe` معمَّم + `GamingStore` مستقل):
  ICMP/TCP/UDP DNS/UDP Beacon عبر Wi-Fi فقط، 30 عينة بفاصل 250ms
  (400ms للـBeacon احترامًا لحد GameLift)، إحصاءات Min/Average/
  Max/Median/P95 (nearest-rank)/Jitter/فقد حزم/Stability (نسبة
  العينات المرسلة الرادّة ضمن ±10ms أو ±15% من الوسيط؛ تعريفها
  معروض في الواجهة)/Timeout بعدد ومهلة لكل طريقة، وزمن حل DNS عبر
  محلّل النظام (قد يجيب من الذاكرة المؤقتة؛ IP المباشر بلا حل).
  إلغاء يقاطع انتظار TCP/UDP فورًا وICMP خلال 100ms. أسماء
  المضيفين تُحلّ ويُشترط أن تكون كل عناوين A عامة (`PublicIPv4`)
  قبل أي قياس بما فيه Beacon، حتى لا يصير القياس ماسح شبكة محلية.
  `unavailable` يوقف القياس ولا يُحسب فقدًا.
- **اكتشاف سيرفرات الألعاب**: زر موحد في Gaming Ping وServers
  يجلب CS2 Relay حيًا ثم يفحص كل وجهة موثقة تسلسليًا بـ10 عينات
  ويرتّب حسب فقد الحزم ثم الوسيط ثم التذبذب (`GamingRanking`)؛
  من لا وجهة له نتيجة صريحة أخيرة، وغير المتاحة قبلها، وتقدير
  المنطقة لا يدخل الترتيب. النتائج في الذاكرة فقط.
- **تشخيص عربي**: لقطة خلايا نشطة (نطاق/PCI/Cell ID للعرض الحي
  فقط وRSRP/RSRQ/SINR/RSSI) ونص يربط النتيجة بالإشارة دون سببية
  قاطعة، مع أسباب بديلة (مسار المشغّل/ازدحام/الوجهة).
- **الواجهات**: لا تبويب خامس. `GamingHubView` بثلاثة أقسام
  (Gaming Ping / Servers / Speedtest) داخل «قياس السرعة» و«Gaming Ping»
  في خدمات و«السرعة» في الرئيسية، بعربي RTL وتصميم 0.8.8.
  Servers يعرض المدن الثماني وحالة PoP (أبوظبي بلا PoP صراحة)
  وقائمة الوجهات الموثقة بمصادرها وقياس أقرب نقطة وDNS عام.
- **Speedtest داخلي** عبر Cloudflare فقط وموسوم بالمصدر: trace للـPoP
  الفعلي، Idle (10 عينات HTTP قبل الحمل) وLoaded (عينات HTTP أثناء
  تنزيل الحمولة الكبيرة فعليًا، تتوقف عند اكتمالها وعددها محفوظ
  ومعروض) وفرق Bufferbloat، تحميل ورفع متسلسلان بحمولات متدرجة
  (المجموع أقل من 75MB مع تأكيد)، جلسة `URLSession` مؤقتة مستقلة
  عن جلسة الراوتر (لا كوكي `stok`، لا خلوي، لا كاش)، إلغاء فوري،
  وسجل لكل راوتر مع رسم بياني.
- **السجل والرسم**: `GameRecord` بحقول اختيارية متوافقة مع
  `gaming.v1` القديم؛ `SpeedRecord` اكتسب Idle/Loaded اختيارية.
  المقارنة الدقيقة تشترط تطابق الوجهة والطريقة والعدد والسياق،
  وهناك مقارنة أوسع مرتّبة مع تحذير اختلاف النوع. رسوم Swift Charts.
- **الحماية من الكسر**: بوابة `RouterStore.ready` نفسها، سياق راديو
  يُلتقط ويُتحقق في النهاية، تغيّر السياق أو الخلفية يوقف القياس
  والاكتشاف، وقياس واحد في كل مرة. لا مساس بمسارات كتابة الراوتر
  أو بوابة القدرات أو التصميم.
- **الاختبارات**: `verifyGamingModels` موسّعة (ترتيب الألعاب،
  وجهات Fortnite/Apex/Siege، قاعدة البيانات، حزم Beacon، حارس
  عناوين، محلّل SDR بسقف عنوانين، Stability/Timeout، ترتيب
  الاكتشاف، التشخيص، Idle/Loaded) وبوابة JSON في
  `verify_advanced.py`. عدد اختبارات الواجهة (23) واللقطات (10)
  لم يتغير.

### حدود باقية

- تقدير المنطقة للألعاب الست غير الموثقة يقيس الوجهة نفسها
  (أقرب Cloudflare)؛ قيمته مقارنة اتصالك بالمنطقة لا بنق اللعبة.
- Beacon/Relay/Ping Host تقيس منطقة استضافة أو وسيطًا، لا خادم
  مباراتك؛ ICMP قد يحجبه المشغل أو الوجهة خصوصًا Relay.
- Loaded على رابط سريع جدًا قد يجمع عينات قليلة؛ العدد معروض.
- سرعة Cloudflare لأقرب PoP، لا لمدينة مختارة ولا لخادم لعبة.
- لم يُبنَ ولم يُجرَّب على جهاز بعد (بأمر المستخدم: لا بناء الآن).

## قواعد عمل ملزمة في هذا المشروع

- مرجع الراوتر أولًا (`service.js` + الكود)؛ الويب للمقارنة فقط.
- لا ميزة غير مثبتة تُعرض كعاملة؛ الحجب الصادق أفضل من زر وهمي.
- لا كتابة للراوتر دون تأكيد صريح وقراءة حديثة وإثبات قدرة،
  ولا إعادة إرسال تلقائية، ولا تعديل على راوتر المستخدم نفسه أثناء التطوير.
- لا أسرار في الكود أو السجلات أو التقارير؛ كلمات المرور Keychain فقط.
- الجودة قبل السرعة: مراجعة عميقة واحدة قبل البناء؛ البناء تأكيد
  لا أداة اكتشاف أخطاء. لا merge ولا Release قبل تجربة المستخدم على جهازه.
- رقم الإصدار يعيش في أماكن مترابطة بالبوابات: `Info.plist`،
  عنوان `README.md` الأول، تعليق `MessiDesign.swift`، واسم IPA في README.
