# TeleMT MIPSLE — QEMU User Mode: исторический отчёт (15.11.2026)

> **Статус:** исторический отчёт исследования от 15.11.2026 для конкретного старого IPK. Не является актуальной приёмкой, production-квалификацией или подтверждением текущей сборки/default. Экспериментальный tooling и workflow в default не интегрируются.

## Контекст и статусы связанных PR/Issue

- [PR #45](https://github.com/saymer-alt/entware-go/pull/45) — **OPEN Draft**, base `gh-action-build`, ветка `research/telemt-qemu-user-smoke-20261115` @ `e58382b3d0dbbeb7d67a29b92b3e253de59b8e69`; исходный PR целиком не объединяется, tooling не переносится.
- [PR #44](https://github.com/saymer-alt/entware-go/pull/44) — **MERGED** (2026-11-17); историческая база, на которой выполнялись испытания.
- [Issue #37](https://github.com/saymer-alt/entware-go/issues/37) — **OPEN**; исследовательский трекер MIPSLE Entware.

Это **не** эмуляция KeeneticOS, не проверенная opkg-установка и не тест работы Telegram-прокси.

## Исторический результат: Core из run 43742529964

- [GitHub Actions #43742529964](https://github.com/saymer-alt/entware-go/actions/runs/43742529964): 4/4 SUCCESS. IPK `telemt_3.5.17-1_mipsel-3.4.ipk`, SHA-256 `b8dfbb83380d8f4353151b0de43d8c34ceb2369aea45cb6ddaf3b3089a798e5d`; ELF SHA-256 `3efa4a53c1d50bf1b7a0ed6ca7de98201faf0fa2e27eaaf5f1cd589a6bf26063`. ZIP CRC + SHA проверены после независимого скачивания.
- Официальные runtime-пакеты Entware `libc 2.27-12`, `libgcc 8.4.0-12`, `libpthread 2.27-12`, `librt 2.27-12` независимо загружены и SHA-256 совпали с утверждёнными пинами. Файлы извлечены в одноразовый `guestroot/opt/lib`.
- Настоящий `qemu-mipsel 7.2.22`, `-cpu 24Kc`, `-L guestroot`, `unshare --user --map-root-user --net` (никаких Telegram-соединений и доступного гостю внешнего сетевого интерфейса). И Core, и загрузчик Entware: `FP ABI: Soft float`.
- `telemt healthcheck --mode=qemu-smoke-invalid` → **EXIT 2**, правильный текст `Invalid --mode value`. Проверяет CLI без запуска сервера.
- `telemt run /tmp/.../invalid-existing.toml`: файл с незакрытой TOML-таблицей зафиксирован перед запуском. Из-за поведения QEMU `-L` дополнительно скопирован по тому же абсолютному пути **в гостевой корень**, иначе `openat` возвращал ENOENT даже при наличии файла на хосте. После зеркалирования → **EXIT 1, настоящий TOML parse error / unclosed table**, файл не изменён. В отличие от предыдущего IPK, **нет** `invalid timestamp`, Rust panic или `stack overflow`.
- Core из этого исторического run **не имел** поддерживаемого `--version`. Старый ошибочный QEMU-smoke с `--version` запускал обычный серверный путь. Экспериментальный скрипт из ветки PR #45 @ `e58382b3d0dbbeb7d67a29b92b3e253de59b8e69` использовал только два явно проверенных отрицательных сценария; **в default он не интегрирован** и не является поддерживаемым tooling.

| Исторический гейт для IPK от 15.11.2026 | Статус именно этого прогона |
|---|---|
| SHA-256/ELF MIPSLE softfloat/glibc static | **PASS** |
| Panel Lite RC4 CLI `--version` (старый оригинальный IPK) | **PASS** |
| Core CLI: отвергнуть неподдерживаемый healthcheck mode | **PASS** |
| Core Tokio: прочитать некорректный TOML и завершиться контролируемо | **PASS**, только отрицательный сценарий |
| Core рабочий сервер/HTTPS/Telegram, ресурсы и crypto | **NOT_TESTED** |
| KeeneticOS MT7621, native `opkg`, перезапуск, сохранение настроек | **NOT_TESTED** |
| Реальный Keenetic KN-1913 | **NOT_TESTED** |

**PASS в таблице относятся только к историческому кандидату от 15.11.2026 и не являются текущей production-квалификацией.**

## Прошлые неудачи и доказанный прогресс (историческая хронология)

Начальный оригинальный Core из Actions 43624729371 (IPK SHA `a04f754375056439c3d5584bf7d868eb547f844c4779e3076bfbdd84129d63fa`) не запускался из-за **FP ABI=5**, несовместимого с Entware softfloat ABI=3. Следующий Core после исправления softfloat (Actions 43720897639) достиг Rust, но падал на рекурсивных `__clock_gettime64` и подобных функциях shim, `stack overflow`. Коммит `c001a82` исправил явные вызовы glibc time32. Затем выявлен и исправлен порядок линковки `-lc shim.o -lc`. Core из Actions 43726565495 получил корректный softfloat и прекратил переполнение стека, но падал на `invalid timestamp` из-за смешения 8-байтного MIPS O32 `timespec32` и 16-байтного `timespec64`. Коммиты `7fa6cb6` + `bedab32` исправили время и отдельную запись `stat` в буфер неправильной структуры; для этих исправлений есть независимый QEMU-пробник и четыре регрессионных теста.

## Исторические материалы ветки PR #45 (не интегрированы)

- Документ, tool и tests сохранены в ветке `research/telemt-qemu-user-smoke-20261115` @ `e58382b3d0dbbeb7d67a29b92b3e253de59b8e69`: [`tools/telemt_mipsle_qemu_user_smoke.py`](https://github.com/saymer-alt/entware-go/blob/e58382b3d0dbbeb7d67a29b92b3e253de59b8e69/tools/telemt_mipsle_qemu_user_smoke.py) и [`tools/tests/test_telemt_mipsle_qemu_user_smoke.py`](https://github.com/saymer-alt/entware-go/blob/e58382b3d0dbbeb7d67a29b92b3e253de59b8e69/tools/tests/test_telemt_mipsle_qemu_user_smoke.py).
- Инструкции запуска в этом документе не приводятся: экспериментальный tooling не интегрируется в default, Python 3.8 compatibility не исправлялась, QEMU/unshare в рамках этого документа не запускаются.
- Не устанавливать файлы на устройство и не считать эти исторические результаты основанием для production-решения. Для полноценного приёма нужны отдельные проверки сервисного запуска в MT7621/KeeneticOS, `opkg`, памяти и rollback. Исходный Draft PR #45 остаётся открытым; вопрос его дальнейшего закрытия/retirement решается отдельно после OWNER GO.
