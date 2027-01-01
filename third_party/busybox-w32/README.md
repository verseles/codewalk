# busybox-w32 in CodeWalk for Windows

`busybox64u.exe` is a small POSIX shell for Windows. It is a separate program, which
CodeWalk starts and does not link with. Only the Windows build carries it.

- Version: FRP-6354-g5f09fb446, 64-bit with Unicode, unmodified, by Ron Yorston and the
  BusyBox authors.
- License: GNU General Public License, version 2 only. Its text is beside this file
  (`LICENSE`, or `LICENSE.txt` in an installed CodeWalk). The icon in the program comes
  from the Adwaita theme of GNOME, CC BY-SA 3.0.
- Complete source: `busybox-w32-FRP-6354-g5f09fb446.tgz`, in `third_party/busybox-w32` of
  the source code of each CodeWalk release that carries the program:
  <https://github.com/verseles/codewalk/releases>.
- Where both came from: <https://frippery.org/files/busybox/>, and the tag
  `FRP-6354-g5f09fb446` of <https://github.com/rmyorston/busybox-w32>. To build it, unpack
  the source and run `make mingw64u_defconfig && make`.

| File | Published as | SHA-256 |
|---|---|---|
| `busybox64u.exe` | `busybox-w64u-FRP-6354-g5f09fb446.exe` | `36b266923fc5765b42f5f981319f39568498fba60b53ccf26e8fc1e575e2a9a9` |
| `busybox-w32-FRP-6354-g5f09fb446.tgz` | the same | `950d2c73e979e54c65c7723668406d1d6e740fc474f41516a82ddae805fbf24b` |

The `SHA256SUM` of that site lists the program, not the source. The source was compared
with the tag above: equal, but for the `.frp_describe` that names the version.

## To change the version

Replace the program and the source together, always of the same version, and `LICENSE`
with the one in the source. Then update this file, `windows/CMakeLists.txt`,
`packages/codewalk_ssh/lib/src/windows_tools.dart`,
`tool/release/verify_v2_artifacts.py` and `NOTICE`; `test_verify_v2_artifacts.py` fails
while they differ.
