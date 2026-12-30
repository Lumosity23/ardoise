# The small Linux that Claude Code runs in, on Android

Android doesn't start a program that was downloaded. `proot`, which comes in the app, loads it instead, and shows it the folders it expects: see `lib/atlas/harness/claude_here.dart`.

| Folder | From | Licence |
|---|---|---|
| `proot/` | `src/` of https://github.com/termux/proot, commit 2977dee280e8f58643c53b3eb3d93fdf98a668e8 | GPL-2.0-or-later |
| `talloc/` | https://www.samba.org/ftp/talloc/talloc-2.4.3.tar.gz | LGPL-3.0-or-later |
| `shmem/` | https://github.com/termux/libandroid-shmem, commit 7f0bd7e25dbdd146265aff7c6a890029e374622d | BSD-3-Clause |

They are as published, without what builds and tests them elsewhere. `CMakeLists.txt` and `talloc/replace.h` follow the ones of https://github.com/techjarves/Mobile-Harness (MIT, © 2026 Mobile Harness Contributors).
