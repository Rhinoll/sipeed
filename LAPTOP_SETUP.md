> **ВАЖНО**: Обновлять этот список при добавлении в проект любого нового инструмента или зависимости.

# Перенос проекта на ноутбук: что скопировать и установить

Сейчас прошивка измерителя работает из **SRAM**, а во Flash остаётся тестовый счётчик. Поэтому ноутбуку, кроме программы автояркости, нужен **GOWIN Programmer**: программа сама загружает им прошивку после каждого подключения платы. Если когда-нибудь записать измеритель во Flash, Programmer на ноутбуке станет не нужен (см. конец файла).

---

## Кратко: что делать на ноутбуке

**Один раз (подготовка)**
1. Скопировать проект в любую папку, например `C:\SiPeed`: `git clone`, ZIP с GitHub или флешка. Подробности — шаг 1 ниже.
2. Установить **GOWIN Programmer** в `C:\Gowin\<папка>\Programmer\bin\programmer_cli.exe` (архив Sipeed, лицензия не нужна) — шаг 2.
3. Подключить плату и убедиться, что в Диспетчере устройств есть «USB Serial Port (COMx)». Обычно драйвер ставится сам; если нет — VCP-драйвер FTDI.
4. Первый запуск лучше сделать без изменения яркости: `main_project\pc_app\Start-AutoBrightness.bat -DryRun`. Регулировка встроенного экрана ноутбука (WMI) пока проверялась только тестами, вживую — нет.

**Каждый раз**
1. Подключить плату к USB. На экране платы появится счётчик из Flash — это нормально.
2. Дважды щёлкнуть `C:\SiPeed\main_project\pc_app\Start-AutoBrightness.bat`.
3. Через ~5 с в окне: «Загрузка прошивки в SRAM… → Прошивка загружена → Плата подключена: COMx». На плате появится `LIGHT SENSOR` с люксами, яркость начнёт подстраиваться.
4. Чтобы остановить, закрыть окно.

COM-порт и адрес JTAG на ноутбуке другие, но программа находит их сама.

**По желанию:** `Install-Autostart.bat` — запуск скрыто при входе в Windows, тогда остаётся только подключить плату. Отключить — `Remove-Autostart.bat`, остановить — `Stop-AutoBrightness.bat`.

**Если что-то не так**
- **Вернуть яркость:** закрыть программу, затем ползунок Windows или клавиши Fn.
- **К ноутбуку подключён внешний монитор:** по умолчанию меняется встроенный экран. Для внешнего задать `"Backend": "ddc"` в `pc_app\settings.json`.
- **«Загрузка не удалась … Board not found on JTAG»:** закрыть GOWIN Programmer, если открыт, и переподключить USB-кабель платы.
- Остальные неполадки — [USER_GUIDE.md §6](main_project/mds/USER_GUIDE.md).

---

## Вариант A — пользоваться (автояркость)

### Шаг 1. Скопировать файлы
Удобнее всего скопировать **весь репозиторий** в любую папку, например `C:\SiPeed`:
- через git: `git clone git@github.com:Rhinoll/sipeed.git C:\SiPeed` (нужен Git и SSH-ключ GitHub);
- или GitHub → Code → **Download ZIP** и распаковать;
- или просто скопировать папку `C:\VSCodeProjects\SiPeed` на флешку.

Минимальный набор, если копировать вручную (структуру папок сохранить!):
```
<папка>\main_project\pc_app\                              вся папка
<папка>\main_project\src\impl_meter\pnr\light_meter.fs    прошивка измерителя
```
Программа ищет прошивку по пути `..\src\impl_meter\pnr\light_meter.fs` относительно `pc_app`. Другой путь можно задать в `pc_app\settings.json` → `Bitstream`.

### Шаг 2. Установить
| # | Что | Нужно? | Где взять / как |
|---|---|---|---|
| 1 | Windows 10/11 + PowerShell 5.1 | ✅ уже есть | встроен в Windows |
| 2 | **GOWIN Programmer** | ✅ для загрузки прошивки | **проще всего:** архив Programmer с официального сервера Sipeed (dl.sipeed.com → TANG → programmer, на этом ПК проверялся 1.9.11.02). Распаковать в `C:\Gowin\`, чтобы получилось `C:\Gowin\<папка>\Programmer\bin\programmer_cli.exe`. **Или** полный GOWIN EDA (gowinsemi.com) в `C:\Gowin\…` |
| 3 | Драйвер COM/JTAG платы (FTDI) | ✅ обычно ставится сам | при первом подключении Windows Update ставит драйвер FTDI. Если в Диспетчере устройств нет «USB Serial Port (COMx)» и «USB Serial Converter A/B», скачать **VCP**-драйвер с сайта FTDI (ftdichip.com → Drivers → VCP Drivers) |
| 4 | Python, модули, Icarus, лицензия GOWIN | ❌ не нужны | — |

Programmer ищется автоматически в `C:\Gowin\*\Programmer\bin\`, `Program Files\Gowin\…`, `D:\Gowin\…`. Если он в другом месте, указать в `settings.json`: `"Programmer": "D:\\Tools\\Programmer\\bin\\programmer_cli.exe"`.

### Шаг 3. Проверить (плата подключена)
```powershell
# COM-порт платы: ожидается "USB Serial Port (COMx)" с VID_0403+PID_6010
Get-CimInstance Win32_PnPEntity | Where-Object Name -match '\(COM\d+\)' | Select-Object Name, PNPDeviceID
```
Затем запустить `main_project\pc_app\Start-AutoBrightness.bat`. В окне должно появиться:
```
Плата подключена (COM3), но измеритель не запущен ... Загрузка прошивки в SRAM...
Прошивка загружена (JTAG location XXXX).
Плата подключена: COM3
```
Номер COM-порта и **адрес JTAG на ноутбуке будут другими**: программа и скрипты определяют их сами.

### Шаг 4 (по желанию). Автозапуск
`main_project\pc_app\Install-Autostart.bat`: программа будет запускаться скрыто при входе в Windows. Отключить: `Remove-Autostart.bat`.

### Особенности ноутбука
- Яркость встроенного экрана меняется через **WMI**, без прав администратора. На этом ПК (внешний монитор) использовался DDC/CI. WMI проверен тестами только на доступность, на живом ноутбуке — пока нет.
- Если к ноутбуку подключён ещё и внешний монитор, меняется яркость встроенного экрана. Чтобы управлять внешним, нужно задать `"Backend": "ddc"` в `settings.json`.

---

## Вариант B — разрабатывать (собирать прошивку, симуляции)

Всё из варианта A, плюс:

| Что | Версия на этом ПК | Зачем | Где взять |
|---|---|---|---|
| **GOWIN EDA** (IDE + Programmer) | Standard 1.9.12.04 в `C:\Gowin\Gowin_V1.9.12.04_x64` | синтез, P&R, IDE | gowinsemi.com (регистрация). **Education Edition** бесплатна и поддерживает GW1NR-9C |
| Лицензия GOWIN | `.lic`, путь в `IDE\bin\gwlicense.ini` | только для Standard | для Education не нужна |
| **Icarus Verilog** | 12, `%LOCALAPPDATA%\Temp\opencode\iverilog\bin` | `simulate.ps1` | bleyer.org/icarus (Windows-сборки). Путь передать: `simulate.ps1 -IcarusBin C:\iverilog\bin` |
| **Git** | любая | репозиторий | git-scm.com |
| VS Code | по желанию | редактирование | code.visualstudio.com |

Пути по умолчанию: `build.ps1 -GowinRoot <папка GOWIN>`, `simulate.ps1 -IcarusBin <папка>`. Загрузка (`load_sram.ps1`, `load_flash.ps1`) находит Programmer и адрес JTAG сама; вручную — `-Programmer <путь>` и `-Location <адрес>`. Работа в IDE описана в [USER_GUIDE.md](main_project/mds/USER_GUIDE.md), раздел 4.

---

## Если измеритель записать во Flash (пока НЕ делаем)
`main_project\scripts\load_flash.ps1` (спросит подтверждение `YES`) **заменит тестовый счётчик**. После этого:
- плата сама стартует измерителем от любого USB;
- на ноутбуке **не нужен GOWIN Programmer**: только `pc_app` и драйвер FTDI;
- в `settings.json` можно выключить `AutoLoadFirmware`, хотя это и не обязательно: если показания идут, программа ничего не загружает.
