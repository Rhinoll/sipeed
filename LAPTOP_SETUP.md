> **ВАЖНО**: Обновлять этот список при добавлении в проект любого нового инструмента или зависимости.

# Перенос проекта на ноутбук: что установить

Нужен ли тебе GOWIN на ноутбуке, зависит от того, что ты собираешься там делать.

## Вариант A — только пользоваться (рекомендуется)

Прошивка измерителя один раз записывается во **Flash** платы с этого ПК (`main_project\scripts\load_flash.ps1`). После этого плата сама стартует от любого USB.

| Что | Нужно? | Откуда |
|---|---|---|
| Windows 10/11 | ✅ | — |
| Windows PowerShell 5.1 | ✅ уже встроен | — |
| Драйвер COM-порта платы (FTDI VCP) | ✅ обычно ставится автоматически через Windows Update при первом подключении | если в Диспетчере устройств нет «USB Serial Port (COMx)»: драйвер **VCP** с сайта FTDI (ftdichip.com → Drivers → VCP Drivers) |
| Папка `main_project\pc_app` | ✅ | из git или просто скопировать |
| Python, модули, GOWIN, Icarus | ❌ | — |

Запуск: `main_project\pc_app\Start-AutoBrightness.bat`. Для автозапуска: `Install-Autostart.bat`.

Проверка драйвера в PowerShell (плата подключена):
```powershell
Get-CimInstance Win32_PnPEntity | Where-Object Name -match '\(COM\d+\)' | Select-Object Name, PNPDeviceID
```
Ожидается строка вида `USB Serial Port (COMx)` с `VID_0403+PID_6010`.

## Вариант B — разрабатывать (собирать и прошивать FPGA, запускать симуляции)

| Что | Версия на этом ПК | Зачем | Где взять |
|---|---|---|---|
| **GOWIN EDA** (IDE + Programmer) | Standard 1.9.12.04, `C:\Gowin\Gowin_V1.9.12.04_x64` | синтез, P&R, загрузка в SRAM/Flash | gowinsemi.com (нужна регистрация); Education Edition бесплатна и поддерживает GW1NR-9C |
| Лицензия GOWIN | файл `.lic`, указан в `IDE\bin\gwlicense.ini` | только для Standard | для Education не нужна |
| **Icarus Verilog** | 12, сейчас лежит во временной папке `%LOCALAPPDATA%\Temp\opencode\iverilog\bin` | симуляции `simulate.ps1` | bleyer.org/icarus (Windows-сборки); путь передать как `-IcarusBin` |
| **Git** | любая | репозиторий `git@github.com:Rhinoll/sipeed.git` (нужен SSH-ключ GitHub) | git-scm.com |
| VS Code | любая (по желанию) | редактирование | code.visualstudio.com |
| Драйвер FTDI | 2.12.36.20 на этом ПК | JTAG + COM | см. вариант A |

Особенности переноса:
- Пути в скриптах заданы по умолчанию: `C:\Gowin\Gowin_V1.9.12.04_x64` и путь Icarus. Если на ноутбуке другие, передай `-GowinRoot` / `-IcarusBin` или поставь в те же папки.
- **USB location JTAG** (сейчас `4625`) на другом ПК или порту будет другим. Определить: `programmer_cli.exe --scan-cables F`, выбрать **USB Debugger A** с рабочим адресом и передать `-Location <адрес>` в `load_sram.ps1` / `load_flash.ps1`. Подробности — в корневом [README.md](README.md), раздел 8.
- Номер COM-порта на ноутбуке может отличаться: `pc_app` находит его сам, `read_uart.ps1 -Port COMx`.
- В Icarus 12 запускай симуляции командой `simulate.ps1`. Установщик v14 на этом ПК блокировался Windows.
