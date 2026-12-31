# ZTE Messi 0.7.7 (20) — مرشح للفحص على فرع PR رقم 1

يدعم المشروع iOS 16 فما بعده. افتح `ZTEControl.xcodeproj` من جذر هذا المستودع. هذا الإصدار على فرع الإصلاح في PR رقم 1 ولم يُدمج ولم يُنشر Release. لم يُبن 0.7.7 (20) على GitHub بعد ولم يُختبر على جهاز ناصر أو راوتره، فلا توجد حزمة IPA مطابقة لهذا الإصدار حتى ينجح البناء وتتم تجربته على الجهاز.

## استمرارية قراءة Wi-Fi

يستمر التحديث عند تكرار إشعار المسار المحلي نفسه. عند غياب معلومات IPv4 مؤقتًا يتوقف التحكم وتُلغى التأكيدات السابقة. إذا عاد المسار نفسه خلال مهلة الفحص، يعيد التطبيق قراءة هوية الجهاز وحالة الجلسة دون تسجيل دخول أو إعادة إرسال أمر. عند فقدان Wi-Fi أو تغيّر المسار المحلي يلزم الاتصال يدويًا. بيانات المسار في الذاكرة فقط، ولا تكفي لإثبات هوية الجهاز.

## فحص B11 بالقراءة فقط

افتح «إدارة الراوتر» ثم «فحص توافق الفيرموير». راجع حالة قراءة service.js وإعلانات الترددات وإعادة التشغيل. لا يتطلب الفحص إرسال أوامر. عند اختلاف نتائج الجهاز يكفي نقل نص الحالة بعد إخفاء أي بيانات شخصية. تلف الملف أو غياب إعلان الطلب لا يثبت أن الراوتر يرفض الأمر.

للاختيار من B1 وB3 اضغط «تحرير القناع» ثم أزل التردد الذي لا تريده. راجع المسوّدة قبل التأكيد. يظل الحامل الأساسي والثانوي كما يبلّغهما الراوتر حتى إن اختلفا عن القناع.

## حماية التأكيد في المرشح المحلي

- يتحقق التطبيق من هوية الطراز وإصدارات الجهاز والجلسة عند كل خطوة كتابة. إذا تغيّرت معلومات الجهاز، راجع اتصال Wi-Fi ثم اتصل مجددًا.
- إذا مرّت أكثر من عشر ثوانٍ على القراءة قبل الإرسال أو تغيّرت القيم المقروءة، راجع الحالة الجديدة وأعد التأكيد. عند حفظ ملف DNS دون تأكيد تفعيله، راجع APN قبل المحاولة مجددًا.
- إذا تعارض وضع «4G فقط» أو «3G فقط» مع اتصال 5G مُبلّغ عنه، يبقى قناع 5G غير مؤكد وتتوقف استعادته حتى تتّضح القراءة.
- يقرأ التطبيق أدلة ثابتة فقط من ملفات الواجهة. قد يكتمل الفحص وتبقى بعض الأوامر غير متاحة إذا لم يمكن إثبات صيغتها. لم تُختبر هذه التغييرات على الراوتر الفعلي.

## تطبيق الجيلين معًا وإعادة الضبط

عند قبول أمر 4G، يراجع التطبيق رد مفاتيح أمر 5G ضمن التأكيد نفسه. إذا أبلغ الراوتر عن قناع 4G مختلف عن القناع السابق والمطلوب معًا، يتوقف التطبيق قبل إرسال أمر 5G. راجع القناعين بعد تحديث القراءة. قبول الطلب وحده لا يثبت تغيّر القناع.

إذا عاد الرد جزئيًا، يحتفظ التطبيق بالسياق المؤكّد للحقول الغائبة ما دامت القراءة حديثة والجلسة نفسها. أي تعارض صريح يوقف المتابعة. عند تطبيق 5G وحده، لا يسمح التطبيق بتغيّر قناع 4G أثناء التأكيد.

## قفل الخلية وسجل الجوار

عند تعبئة خلية 5G الحالية، تبقى مرتبطة بالقراءة. أدخل SCS المبلّغ عنه لهذه الخلية. إذا تغيّرت الخلية أو تعذّر تأكيدها، يتوقف القفل. لتحديد خلية مختلفة اختر «إدخال يدوي لخلية أخرى» وأدخل القيم من جديد. لا يُستنتج دعم الفيرموير من الطراز وحده.

يبقى صف الجوار غير المؤكد ظاهرًا للتحذير، ولا تدخل قياساته في أفضل RSRP أو RSRQ. يمكن أن تبقى أفضل قراءة موثوقة أقدم من آخر ظهور.

## مسار الاستخدام

- افتح «الترددات» واختر الجيل. يظهر القناع الذي قرأه التطبيق منفصلًا عن الحوامل النشطة والمسودة. «الكل» يختار كل الخيارات المعروضة يدويًا، بينما «تلقائي» يستخدم قائمة التطبيق المرجعية. لا يثبت أي منهما دعم شركة الاتصالات. راجع الملخص قبل التأكيد.
- «الحوامل» يعرض العدادات، و«توجيه الأنتينا» يعرض آخر 10 أو 30 أو 60 ثانية. انقطاع القراءة أو تغيّر هوية الحامل يبدأ سلسلة جديدة. لا يُعطى عرض افتراضي لتردد n78. قيمة RSSI وحدها لا تحدد جودة الاتصال.
- اقرأ الجوار من «الخلايا» ← «المجاورة». يعرض التطبيق LTE بالقياسات المبلّغ عنها، ويستخرج نطاق LTE من EARFCN عندما يطابق جدول 3GPP. يفصل المشاهدات عن الخلية المتصلة وسجلها، ويسجل أول وآخر ظهور وأفضل القياسات المتاحة خلال الاتصال الحالي.
- يعرض «التشخيص» وقت آخر قراءة موثوقة ويتيح مشاركة تقرير اختياري. يتضمن نوع العملية والوقت والنتيجة فقط.
- تعرض «إدارة الراوتر» الحقول التي تبلغ عنها الواجهة، وتتيح فتح لوحة الجهاز المحلية بإجراء يدوي. تتطلب إعادة التشغيل أمرًا معلنًا وتأكيدًا صريحًا، وتحاول متابعة عودة القراءة على الاتصال نفسه بعد طلب واحد.
- «السرعة والألعاب» يعرض فرق عدادات البايت بالميغابت في الثانية. لا يبدأ اختبار خارجي تلقائيًا. يحفظ التطبيق آخر 50 اختبارًا مكتملًا لكل ملف محليًا مع الوصف والوقت ونوع القياس والوجهة والعينات والوضع والحوامل. يُفصل تعذر الإرسال عن انتهاء المهلة. اضغط نتيجة في السجل لمقارنة التجارب المتوافقة. المهلة لا تثبت فقد حزم اللعبة. لا تدخل أسرارًا في الوصف. يمكن مسح النتائج من السجل.
- يتطلب التحكم جلسة واي فاي قائمة وطرازًا مؤكدًا. يظهر زر استعادة الوضع أو القناع السابق عندما تكون القراءة صالحة والأمر معلنًا والاتصال نفسه ما زال قائمًا. استعادة القناع تعيد الاختيار إلى المحرر للمراجعة. لا تُحفَظ نسخة دائمة من إعدادات الإدارة، ولا تُستعاد كلمات المرور أو الأقفال تلقائيًا.
- تغيير DNS مقصور على ملف APN يدوي كامل. توقف عند عدم التأكد من التفعيل أو انقطاع الرد. راجع الإعدادات على الجهاز قبل أي محاولة أخرى. قد يؤدي القفل أو الجسر أو إعادة التشغيل إلى فقد الوصول.

## Protocol evidence and limits

- [B15 MC801A](https://github.com/nicjac/python-zte-mc801a) documents varying maturity of write operations. [B16 field notes](https://github.com/j0sp0r/ZTE-MC801-change-DNS/blob/main/docs/FIELDS.md) distinguish APN save from activation and describe LTE and NR configuration keys. Commands are gated on the connected device's advertised interface, which may hide working commands or advertise unsupported ones.
- [B22 field notes](https://github.com/BluePerfectOne/cellsentry/blob/main/doc/zte-mc801a-api.md) and [field variants](https://github.com/PlayFaster/ha-zte-router-5g-monitor/blob/main/docs/zte_how_to_access.md) motivate checking aliases and leaving missing signals blank. [ZTE AU](https://ztemobiles.com.au/mc-801a/) documents EN-DC capability. Live aggregation still needs evidence from the current snapshot.
- [Cell-lock warning](https://gist.github.com/tpoechtrager/60010eec1173b6678d306bc466b1b56f) and [firmware changes](https://github.com/tpoechtrager/ZTE-Web-Script) motivate explicit confirmation and unknown readbacks. [Cerix](https://github.com/Cerix/zte-advanced-router-panel), [TC-CPE](https://github.com/TC-CPE/ZTE-Manger) and [panel-ng](https://github.com/papatsonis/zte-advanced-router-panel-ng) are interface references only. No downloaded scripts run on the router.
- Private IPv4 goform uses the existing HTTP protocol. Use a trusted Wi-Fi network. Path monitoring cannot establish physical router identity or detect every network transition. The owner must verify firmware, signal aliases, actual band/lock readbacks, DNS preservation, Wi-Fi transitions and external probe behavior on hardware. Never test risky commands without an independent recovery path.

## Reproduction

The workflow runs manually from this repository root. Run `bash Tests/build.sh --artifact-path` to inspect the review filename without creating a package. On macOS run `bash Tests/build.sh` inside the extracted project. The workflow runs offline fixture checks and simulator UI tests. The macOS transport and timing fixtures do not contact a router or a probe destination. The partial-telemetry launch argument exists only on the simulator. All iPhone releases omit it.

The 0.5 protocol, neighboring-cell scan, ICMP packet, APN, traffic, diagnostic, temperature, dashboard, Keychain, preset and profile code paths remain in the project. Earlier README sections describe prior versions.

---

# zte Messi — ZTE MC801A
نسخة تطوير أولية 0.4.0 لتطبيق iPhone أصلي (SwiftUI)، موجهة إلى الراوتر ZTE MC801A، وخاصة نسخة الفيرموير BD_UKH3GMC801AV1.0.0B15 

## الوظائف
- اتصال مباشر بواجهة HTTP المحلية للراوتر دون Safari أو WebView. عنوان افتراضي قابل للتعديل: 192.168.0.1. يسمح المشروع بعناوين IPv4 الخاصة فقط ويرفض إعادة التوجيه.
- مصادقة LOGIN بنظام LD/SHA-256 باستخدام GET كما في المرجع الذي اختُبر على B15، وحفظ رمز الجلسة stok في الذاكرة. كلمة المرور في Keychain، ولا يتضمن المشروع كلمة مرور حقيقية.
- الأجهزة المحفوظة متاحة بلمسة واحدة دون إرسال بيانات الدخول تلقائيًا عند فتح التطبيق.
- قراءة فعلية لحالة 4G/5G وRSRP/RSRQ/RSSI/SINR المتاحة وPCI والقناة والدمج النشط ومعلومات الراوتر، وتحديث دوري كل ثانيتين في المقدمة.
- اختيار ترددات 4G و5G، التلقائي كما يحدده السكربت، ومفضلة محلية، ومجموعة STC وموبايلي مرجعية. لا يتم تطبيق أي مجموعة إلا بعد تأكيد المستخدم.
- لا توجد بيانات وهمية في واجهة التطبيق.
- الواجهة عربية وتصميمها مستقل.

## البناء والتوقيع
1. على macOS، افتح ZTEControl.xcodeproj في Xcode، واختر جهاز iPhone أو محاكيًا.
2. في Signing & Capabilities اختر فريق Apple الخاص بك، وعدّل Bundle Identifier إن كان مستخدمًا. اختر Run لتثبيت نسخة تطوير موقعة.
3. من macOS نفّذ bash Tests/build.sh أو استخدم Build zte Messi على GitHub Actions. وقّع ملف zte-Messi-0.4.0.ipa قبل تثبيته.
4. التوافق المستهدف iOS 16 وأحدث. لم يُنفذ xcodebuild في بيئة Linux، ولم يتم تثبيت أو اختبار المشروع بعد على جهاز iPhone فعلي أو الفيرموير المحدد.

## الاختبار على الراوتر
- اتصل بشبكة Wi-Fi الخاصة بالراوتر. وافق على إذن الوصول إلى الشبكة المحلية عند ظهور طلب iOS.
- من أجهزتي، أضف اسمًا وعنوان IP وكلمة مرور الإدارة، ثم احفظ واتصل.
- تحقق أولًا من قراءات الاتصال ومعلومات الجهاز. إذا فشل تسجيل الدخول لا تكرر المحاولة مرات متتالية؛ تحقق من كلمة المرور وأغلق جلسات إدارة الراوتر الأخرى.
- استخدم الترددات بعد قراءة الحالة. أعد الوضع التلقائي إذا تعذر اتصال الشبكة. قائمة AUTO مستمدة من السكربت وليست قائمة قدرات مؤكدة للفيرموير، كما أن رد success لا يضمن ارتباط البرج فعليًا بالنطاق المطلوب.
- لا يوجد اختبار سرعة إنترنت أو قفل خلية أو تغيير DNS/APN أو وضع NSA/SA أو إعادة تشغيل في هذه النسخة؛ الأولوية هي الاتصال المباشر والتحكم الآمن بالترددات. السكربت يحذر من احتمال احتياج قفل الخلية لإعادة ضبط الراوتر، لذلك لم ننفذه في النسخة الأولية.
- HTTP محلي غير مشفر، رغم أن المصادقة تستخدم challenge-response. استخدم التطبيق على شبكة تثق بها. يسمح ATS بـ HTTP لتمكين عناوين IP الخاصة؛ منطق الطلبات يتحقق من عنوان خاص ويرفض جميع التحويلات، ولا توجد خدمات خارجية.

## مصادر البروتوكول
- ZTEMC801A.js (Miononno / تعديل REMiX_KSA)، استخدم لتحديد أسماء حقول القراءة، حساب AD، وتنسيق أقنعة الترددات. لم ننسخ واجهته.
- https://github.com/nicjac/python-zte-mc801a/blob/master/python_zte_mc801a/lib/router_requests.py — نموذج مصادقة LD وتجزئة كلمة المرور وقراءات الراوتر.
- https://github.com/fmbfs/zte-mc801a-watchdog — مرجع إضافي لطلب POST LOGIN والمصادقة.

## تحديث 0.1.1 — 5G في السعودية
- مجموعات 5G مرشحة: STC (n40/n77/n78)، Mobily (n41/n77/n78)، Zain (n41/n78)، مع أزرار فردية لـ n77 وn78. لا يتم إرسال أي أمر عند اختيار المجموعة.
- الطيف المرخص 600 MHz لـ STC وزين (n71) و700 MHz لموبايلي (n28) معروض كمعلومة إضافية، وليس ضمن المجموعات الرئيسية؛ لا يضمن الترخيص توفر الخدمة أو دعم MC801A.
- n40 مضاف للاختيار اليدوي بتنسيق القفل نفسه؛ AUTO يحافظ على القائمة الأصلية التي لا تتضمن n40، ودعم القفل اليدوي يعتمد على الفيرموير.
- نطاقات n77 وn78 متداخلة (3300–4200 و3300–3800 MHz)؛ باقي نطاقات السكربت لا تزال قابلة للاختيار اليدوي.
- مصادر إضافية: ITU / عرض Ookla 17–18 أكتوبر 2022 (n40/n78 لـ STC وn41/n78 لموبايلي وزين): https://www.itu.int/en/ITU-T/Workshops-and-Seminars/qos/20221017/Documents/Global%20Approaches%20to%20Regulatory%20Challenges.pdf#page=10
- إعلان CST عن مزاد 2024 (3800 MHz لـ STC وموبايلي، و600 MHz لـ STC وزين و700 MHz لموبايلي): https://www.cst.gov.sa/en/media-center/news/CST-Announces-the-Winners-of-the-Spectrum-Auction-in-the-Frequency-Bands-600-700-3800-MHz-for-Mobile


## تحديث 0.2.0 — دمج الجيل الرابع والخامس EN-DC
- صفحة مستقلة تجمع LTE وNR، وتعرض الشبكة المضبوطة التي يبلغها الجهاز، حالة EN-DC، PCell ونطاقات LTE الثانوية وقناتها وعرضها المبلّغ، وتفرّق بين NSA مسجل وبين اتصال NR مؤكد بالقراءة.
- اختيار قناعي 4G و5G وتطبيقهما بتأكيد واحد. قبل أي طلب يتم التحقق من القناعين. يرسل BAND_SELECT أولًا، ثم WAN_PERFORM_NR5G_BAND_LOCK برمز AD حديث. عند رفض الأول يتوقف؛ عند رفض الثاني تظهر النتيجة الجزئية. لا توجد محاولة ثانية أو استعادة عشوائية.
- تحفظ المجموعات محليًا. B3+n77 مثال مرجعي، وليس ضمانًا لتغطية مستقبلية. لا يجبر التطبيق البرج على الدمج.
- إذا أبلغ الراوتر عن وضع 4G-only أو SA-only يمنع التطبيق تطبيق الدمج. تغيير وضع الشبكة نفسه مؤجل حتى نتحقق من الخيارات المتاحة في فيرموير B15 عبر التشخيص المحلي؛ لا ينفذ التطبيق فصلًا تلقائيًا.
- لا يوجد أي أمر تحديث أو إعادة ضبط أو إعادة تشغيل. لم يجر اختبار ميداني.
- **تسجيل الدخول B15:** المرجع التالي يذكر BD_UKH3GMC801AV1.0.0B15 صراحة ويستخدم GET على goform_set_cmd_process لطلب LOGIN مع SHA-256 challenge، بينما تعديلات النطاقات تبقى POST: https://pypi.org/project/python-zte-mc801a/ ؛ https://github.com/nicjac/python-zte-mc801a/blob/master/python_zte_mc801a/lib/router_requests.py
- **دعم EN-DC:** ZTE Australia، إصدار عالمي، مصرح LTE+5G EN-DC وSnapdragon X55: https://ztemobiles.com.au/mc-801a/
- **واجهة B15 ومجال عدم اليقين:** دليل Three Ireland لواجهة MC801A، خيارات Auto/5G NSA/5G SA/4G Only؛ يشترط قطع اتصال المودم لتعديل الوضع: https://manuals.plus/m/eea72e53896d6c216e8b825e3c15df177509c4fda9d32c16c9c45194b5eecfa2.pdf#page=23
- **تفسير القيم:** https://zaage.it/projects/prometheus-exporter-for-zte-mc801a-hyperbox-5g/ و https://github.com/PlayFaster/ha-zte-router-5g-monitor/blob/main/docs/zte_how_to_access.md ، بالإضافة إلى ZTEMC801A.js.
- **تشخيص قراءة فقط:** افتح 192.168.0.1 في متصفح الكمبيوتر المتصل بالراوتر وسجّل الدخول، افتح Console (F12)، ثم الصق محتوى Diagnostics/Router_ReadOnly_Diagnostic.js بعد مراجعته. يحمل ملف router-diagnostics.json محليًا. كل الطلبات GET داخل نفس عنوان الراوتر، بدون POST أو SET أو تحديث. لا تُصدر كلمات المرور، أو بيانات الجلسة، أو IMEI/IMSI أو IP أو معلومات Wi-Fi. راجع الملف قبل مشاركته.
- يتطلب الاختبار الفعلي جهازًا متوافقًا؛ لا توجد حاليًا بيئة Xcode أو اتصال محلي بالراوتر.

## تحديث 0.2.1
- الاسم الظاهر: zte Messi.
- فصل تعبير رسالة تأكيد الدمج إلى أجزاء معلومة النوع لتفادي تجاوز وقت type-check في Swift.

## تحديث 0.3.0
تتوقف الكتابة عند غياب دليل على طراز MC801A. في الإصدار القديم كانت القراءة تتوقف بعد ثلاث محاولات. لا يعاد إرسال أي تغيير تلقائيًا. استخدم شبكة منزلية موثوقة لأن بروتوكول الراوتر HTTP محلي وغير مشفر. تعتمد الاختبارات على ردود محاكاة منعزلة.

## إصدار 0.4.0
يفتح التطبيق على الترددات. اختر 4G أو 5G، ثم حدّد ترددًا واحدًا أو أكثر واضغط تطبيق. علامة الهوائي للتردد النشط وعلامة الصح لاختيارك. مسح يلغي التحديد المحلي فقط. التلقائي يستعيد قائمة السكربت بعد التأكيد. تظهر المجموعات والمفضلة من زر مجموعات. افتح خيارات الدمج عند الحاجة لتطبيق اختياري الجيلين بتأكيد واحد.
يستأنف التطبيق القراءة تلقائيًا في المقدمة مع زيادة المهلة حتى 15 ثانية بعد التعثر. يوقف الكتابة حتى تعود القراءة، ويتيح إعادة الاتصال يدويًا. ينهي رفض الجلسة الصريح الاتصال فورًا. بعد انقطاع النقل أو إعادة التشغيل يتحقق التطبيق من هوية الجهاز قبل عرض القياسات. إذا تعذّر إثبات الجلسة تبقى القراءة فقط، ويلزم تأكيد جديد لأي أمر بعد التعافي. لا تُعاد أوامر التغيير تلقائيًا.

## Quality-tools branch (MC801A)
- The Wi-Fi path indicator and last completed request timing/status are informational only; they do not prove connection to a router or internet speed. No password, token, URL or payload is recorded.
- XCTest UI checks operate on a fresh iPhone simulator without touching a physical router.
- SwiftLint and Actionlint are development-only checks in the quality workflow. The existing offline transport and IPA integrity checks remain.
- Figma can be used for future mockups; this branch does not change the app's layout beyond a collapsible diagnostics section.
- Actual MC801A firmware compatibility, Wi-Fi behavior, and signed IPA still need a physical device test. No release is published by the quality workflow.

## v0.5.0 — أدوات الاتصال المتقدمة (فرع المراجعة)
- مراقبة استخدام الشبكة بالميغابت/ثانية عبر فرق عدادات البايت (لتجنب تضارب وحدات الحقول realtime_*_thrpt)، قمم التحميل والرفع، حجم الجلسة والشهر، واستدعاء Fast.com صراحةً من المتصفح.
- رسم تاريخي محلي لآخر 120 قراءة RSRP وSINR لـ 4G/5G، وتفاصيل Cell ID وeNodeB والقطاع وPCI وEARFCN، ومعلومات الخلايا الثانوية عندما يبلغ الفيرموير عنها.
- تحقق مستقل من القناع المطلوب، حالة التردد الرئيسي والدمج والثانويات المبلّغ عنها. القناع المطابق لا يضمن اتصال جميع النطاقات، والقناع التلقائي ما زال اختيارًا من المرجع القديم وليس قائمة قدرات مؤكدة.
- فحص LTE المجاور يجمع فقط حقل ngbr_cell_info لمدة 18 ثانية خلال دورة القراءة القائمة. لا يغير الترددات ولا يخمّن هوية البرج المجاور.
- خيارات الشبكة (Auto/NSA/SA/LTE/3G وفق ما تعلنه الواجهة)، وDNS مع الاحتفاظ بملف APN وحقول المصادقة وPDP وIPv6 المتاحة، وقفل/فك قفل الخلايا 4G و5G، واستعادة الترددات، وقطع/توصيل WAN، ووضع الجسر وإعادة التشغيل. تجري قراءة نصوص JavaScript من نفس الراوتر فقط لاكتشاف الخيارات؛ لا تنفذ JavaScript أو تستعمل صلاحيات المطور. التحكم مشروط بالاتصال والتأكد من طراز MC801A، ودعم الأمر المعلن. كل تعديل يتطلب تأكيدًا، ولا يعاد إرسال أمر تلقائيًا أو يعاد تشغيل الراوتر تلقائيًا. قبول الأمر لا يثبت حدوث النتيجة؛ تُعرض القراءة التالية.
- اختبار ICMP اختياري 10 رسائل echo إلى 1.1.1.1 مع الربط الصريح بواجهة Wi-Fi وحساب متوسط RTT والتذبذب وفقدان الردود، واختبار TCP احتياطي إلى 1.1.1.1:443 عند حجب ICMP. لا يمثل أي منهما بنق سيرفر اللعبة. لا تُرسل بيانات حساب الراوتر أو طلبات HTTP إلى الوجهة. لم يختبر ICMP على جهاز فعلي.
- عند غياب الحقول أو عدم اكتمال إعداد APN، لا يُخمن التطبيق القيم ولا يُرسل كتابة مجهولة. قفل الخلية قد يتطلب إعادة تشغيل أو إعادة ضبط، والجسر قد يفقد الوصول إلى واجهة الراوتر. لا يوجد أمر لإعادة ضبط المصنع أو تغيير الفيرموير.
- مراجع المجموعة الجديدة: https://github.com/nicjac/python-zte-mc801a (B15)، https://github.com/j0sp0r/ZTE-MC801-change-DNS/blob/main/docs/FIELDS.md (B16)، https://github.com/Cerix/zte-advanced-router-panel (MC888/889)، https://github.com/tpoechtrager/ZTE-Web-Script (legacy)، https://gist.github.com/tpoechtrager/60010eec1173b6678d306bc466b1b56f، https://github.com/TC-CPE/ZTE-Manger (MF286D). استُخدمت للتعلم والمقارنة، دون نقل كودهم أو واجهاتهم.
- لم يتم اختبار هذه الأوامر على راوتر حي؛ لا ينبغي إظهار ميزات الفيرموير غير المعلنة كميزات مؤكدة.
