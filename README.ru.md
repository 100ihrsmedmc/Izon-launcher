<h1 align="center">IZON Launcher</h1>

<p align="center">
  <a href="README.md">English</a> ·
  <b>Русский</b> ·
  <a href="README.ar.md">العربية</a>
</p>

<p align="center">
  <b>Minecraft: Java Edition 26.3, переписанный на Rust, теперь на iPad и iPhone.</b><br>
  IZON — сборка на основе порта <a href="https://github.com/neosay-dev/horizon-ios">Horizon iOS</a> (MIT):
  тот же движок, лаунчер и сенсорное управление. Исходный код и лицензии Horizon сохранены.
</p>

<p align="center">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/releases/latest"><b>Скачать</b></a> ·
  <a href="#установка"><b>Установка</b></a> ·
  <a href="ios/README.md"><b>Как устроено</b></a> ·
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/issues"><b>Сообщить об ошибке</b></a>
</p>

<p align="center">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/releases/latest"><img src="https://img.shields.io/github/v/release/100ihrsmedmc/Izon-launcher?label=%D1%80%D0%B5%D0%BB%D0%B8%D0%B7&color=7C5CFF" alt="Последний релиз"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-black" alt="iOS 17+">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/actions/workflows/ios.yml"><img src="https://github.com/100ihrsmedmc/Izon-launcher/actions/workflows/ios.yml/badge.svg" alt="Сборка iOS"></a>
</p>

<p align="center">
  <img src="docs/media/ios/gameplay.jpg" alt="Мир на iPhone: саванна и пустыня, сенсорные кнопки управления" width="100%">
</p>

## Что умеет

- **Настоящий Java Edition 26.3.** Выживание, творчество, генерация мира, мобы, редстоун и команды как в Java, без Java-машины. Миры с ПК открываются как есть.
- **Нативный лаунчер на SwiftUI.** Liquid Glass на iOS 26, вход по нику (локально) или через Microsoft, импорт файлов игры, настройки.
- **Сенсорное управление.** Крестовина или стик, кнопки прыжка, атаки, использования, бега и приседания. Раскладку можно менять в редакторе: двигать, менять размер и прозрачность, добавлять свои кнопки на любую клавишу.
- **Виртуальная мышь** для меню, инвентаря и сундуков: курсор как на трекпаде, ЛКМ, ПКМ и колёсико.
- **Шустро.** Частота кадров зависит от устройства и настроек: игра использует Auto-Tune, динамическое разрешение, апскейлинг и ограничение дальности по памяти. Гарантированных 60 fps на всех устройствах нет.
- **Бережно к миру.** При сворачивании игра встаёт на паузу и сохраняется. При нехватке памяти сама снижает дальность, чтобы iOS не закрыла игру.
- **Мультиплеер.** Серверы и LAN-миры в локальной сети.
- **Устройства.** iOS/iPadOS 17+ на arm64; память и настройки — в [docs/ios-devices.md](docs/ios-devices.md).

<p align="center">
  <img src="docs/media/ios/settings.jpg" alt="Настройки графики Horizon на iPhone с виртуальной мышью" width="100%">
</p>

## Установка

1. Скачай `IZON-<версия>.ipa` из [последнего релиза](https://github.com/100ihrsmedmc/Izon-launcher/releases/latest).
2. Поставь его через AltStore, SideStore, Sideloadly или TrollStore. Нужен iOS 17 или новее.
3. Игре нужны файлы из **твоей** копии Minecraft: Java Edition 26.3: их готовит `horizon-prepare` на ПК. Импортируй эту папку в лаунчере (раздел «Файлы») или скопируй её в `Documents/resources/26.3` через Finder.

Подробнее о входе, управлении и сборке: [ios/README.md](ios/README.md).

## Сборка из исходников

GitHub Actions: **Actions → iOS → Run workflow**. Получится `IZON-unsigned.ipa` в артефактах. Если в поле **release** указать версию, CI сам выложит релиз с описанием из [`ios/RELEASE_NOTES.md`](ios/RELEASE_NOTES.md).

На Mac:

```sh
ios/build-rust.sh
cd ios && xcodegen generate && open Horizon.xcodeproj
```

## Что работает и что пока ограничено

- Геймпады на iOS.
- Discord, друзья и другие онлайн-дополнения Horizon.
- Выход из игры сохраняет мир, но приложение остаётся на экране игры: iOS не даёт программе завершить себя, поэтому для возврата в лаунчер нужен перезапуск.
- Вход через Microsoft работает через публичный client ID, который публикует Pomme; он чужой и может быть отозван. Для своего форка нужна регистрация в Azure и одобрение Mojang ([ios/AZURE_APP.md](ios/AZURE_APP.md)). Вход с живым аккаунтом на устройстве не проверялся.
- Файлы игры готовятся на компьютере: на iOS нет Java, а экспортёры, собирающие ресурсы, написаны на Java ([ios/PREPARATION.md](ios/PREPARATION.md)).
- Встроенные моды: FPS Counter, Keystrokes, Zoom и Coordinates HUD — контентные моды в живом реестре, ставятся из Mods → Horizon. Minimap — нативный мод, во время работы не устанавливается. Recipes в живом реестре отсутствует. Приватная копия `horizon-rust/horizon-mods` всё ещё мешает собрать нативные моды в IPA ([ios/MODS.md](ios/MODS.md)).

## Благодарности и лицензия

Игра — это Horizon от его авторов, лицензия MIT ([LICENSE](LICENSE)). Порт на iOS сделал [neosay-dev](https://github.com/neosay-dev). IZON — форк этого порта; изменения и ограничения описаны в [ios/README.md](ios/README.md).

Проект не связан с Mojang и Microsoft. Minecraft — их товарный знак, играть нужно со своей копией Java Edition ([EULA](https://www.minecraft.net/en-us/eula)).
