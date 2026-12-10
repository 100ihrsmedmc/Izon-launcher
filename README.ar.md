<h1 align="center">IZON Launcher</h1>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.ru.md">Русский</a> ·
  <b>العربية</b>
</p>

<p align="center">
  <b>‏Minecraft: Java Edition 26.3، مُعاد كتابته بلغة Rust، ويعمل الآن على iPad وiPhone.</b><br>
  ‏IZON نسخة مبنية على منفذ <a href="https://github.com/neosay-dev/horizon-ios">Horizon iOS</a> (رخصة MIT):
  المحرّك نفسه، والمشغّل نفسه، والتحكم باللمس نفسه. شيفرة Horizon وتراخيصه محفوظة كما هي.
</p>

<p align="center">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/releases/latest"><b>تحميل</b></a> ·
  <a href="#التثبيت"><b>التثبيت</b></a> ·
  <a href="ios/README.md"><b>كيف يعمل</b></a> ·
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/issues"><b>الإبلاغ عن مشكلة</b></a>
</p>

<p align="center">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/releases/latest"><img src="https://img.shields.io/github/v/release/100ihrsmedmc/Izon-launcher?label=release&color=7C5CFF" alt="أحدث إصدار"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-black" alt="iOS 17+">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/actions/workflows/ios.yml"><img src="https://github.com/100ihrsmedmc/Izon-launcher/actions/workflows/ios.yml/badge.svg" alt="بناء iOS"></a>
</p>

<p align="center">
  <img src="docs/media/ios/gameplay.jpg" alt="عالم على iPhone: السافانا والصحراء، مع أزرار التحكم باللمس" width="100%">
</p>

## ما يقدّمه

- **‏Java Edition 26.3 الحقيقي.** وضع البقاء والوضع الإبداعي وتوليد العوالم والكائنات والريدستون والأوامر تعمل كما في Java، دون آلة Java. العوالم المُنشأة على الحاسوب تُفتح كما هي.
- **مشغّل أصلي بواجهة SwiftUI.** تصميم Liquid Glass على iOS 26، ودخول باسم مستعار (محليًا) أو عبر Microsoft، واستيراد ملفات اللعبة، والإعدادات.
- **تحكم باللمس.** أزرار اتجاهات أو عصا، مع أزرار القفز والهجوم والاستخدام والعدو والانخفاض. يمكن تعديل التخطيط: تحريك الأزرار وتغيير حجمها وشفافيتها، وإضافة أزرار خاصة لأي مفتاح.
- **فأرة افتراضية** للقوائم والحقيبة والصناديق: مؤشر كالذي على لوحة التتبع، مع الزرّين الأيسر والأيمن وعجلة التمرير.
- **سريع.** يعتمد معدل الإطارات على الجهاز والإعدادات: تستخدم اللعبة الضبط التلقائي والدقة الديناميكية والتحسين بالتكبير وحدّ مسافة العرض حسب الذاكرة. لا يوجد ضمان بـ60 إطارًا في الثانية على كل الأجهزة.
- **حريص على عالمك.** تتوقف اللعبة وتُحفظ عند انتقال التطبيق إلى الخلفية. وعند نقص الذاكرة تخفّض مسافة العرض تلقائيًا حتى لا يغلق iOS اللعبة.
- **اللعب الجماعي.** الخوادم وعوالم الشبكة المحلية (LAN).
- **الأجهزة.** iOS/iPadOS 17 أو أحدث على arm64؛ التفاصيل والذاكرة والإعدادات في [docs/ios-devices.md](docs/ios-devices.md).

<p align="center">
  <img src="docs/media/ios/settings.jpg" alt="إعدادات الرسوميات في Horizon على iPhone مع الفأرة الافتراضية" width="100%">
</p>

## التثبيت

1. نزّل `IZON-<الإصدار>.ipa` من [أحدث إصدار](https://github.com/100ihrsmedmc/Izon-launcher/releases/latest).
2. ثبّته عبر AltStore أو SideStore أو Sideloadly أو TrollStore. يتطلب iOS 17 أو أحدث.
3. تحتاج اللعبة إلى ملفات من **نسختك الخاصة** من Minecraft: Java Edition 26.3، وهي التي يبنيها `horizon-prepare` على حاسوب. استورد هذا المجلد في المشغّل (قسم «الملفات»)، أو انسخه إلى `Documents/resources/26.3` عبر Finder.

تفاصيل الدخول والتحكم والبناء في [ios/README.md](ios/README.md).

## البناء من المصدر

GitHub Actions: **Actions → iOS → Run workflow**. تُنتج العملية `IZON-unsigned.ipa` كملف مرفق. وإذا كتبت رقم إصدار في حقل **release**، ينشر CI الإصدار بنفسه مع الوصف من [`ios/RELEASE_NOTES.md`](ios/RELEASE_NOTES.md).

على Mac:

```sh
ios/build-rust.sh
cd ios && xcodegen generate && open Horizon.xcodeproj
```

## ما يعمل وما لا يزال محدودًا

- يدات التحكم (gamepads) على iOS.
- ‏Discord والأصدقاء وبقية إضافات Horizon عبر الإنترنت.
- إنهاء اللعبة يحفظ العالم لكن التطبيق يبقى على شاشة اللعبة: لا يسمح iOS للتطبيق بإنهاء نفسه، لذا يلزم إعادة التشغيل للعودة إلى المشغّل.
- دخول Microsoft يعمل عبر معرّف عميل عام ينشره Pomme، وهو مستعار وقابل للإلغاء. تحتاج النسخة المتفرّعة إلى تسجيل تطبيق Azure خاص بها وموافقة Mojang ([ios/AZURE_APP.md](ios/AZURE_APP.md)). لم يُختبر الدخول بحساب حقيقي على جهاز.
- تُجهَّز ملفات اللعبة على حاسوب: لا توجد Java على iOS، والمصدِّرات التي تبني الموارد مكتوبة بلغة Java ([ios/PREPARATION.md](ios/PREPARATION.md)).
- المودات المدمجة: FPS Counter وKeystrokes وZoom وCoordinates HUD مودات محتوى في السجل الحيّ وتُثبَّت من Mods ← Horizon. أما Minimap فمود أصلي ولا يمكن تثبيته وقت التشغيل. وRecipes غير موجود في السجل الحيّ. ولا تزال نسخة `horizon-rust/horizon-mods` الخاصة تمنع تضمين المودات الأصلية في IPA ([ios/MODS.md](ios/MODS.md)).

## الشكر والترخيص

اللعبة هي Horizon من مؤلفيها، برخصة MIT ([LICENSE](LICENSE)). ومنفذ iOS صنعه [neosay-dev](https://github.com/neosay-dev). و‏IZON نسخة متفرّعة من ذلك المنفذ؛ تغييراتها وحدودها موضّحة في [ios/README.md](ios/README.md).

هذا المشروع غير مرتبط بـ Mojang أو Microsoft. و‏Minecraft علامة تجارية لهما؛ العب بنسختك الخاصة من Java Edition ([EULA](https://www.minecraft.net/en-us/eula)).
