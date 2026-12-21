dart run tool/build_macos.dart
dart run tool/build_windows.dart --remote-built


## Lệnh build file cài đặt macOS

Script là [tool/build_macos.dart](file:///c:/PROJECTS/baocode/tool/build_macos.dart). Chạy ở **thư mục gốc repo, trên máy macOS**:

```sh
dart run tool/build_macos.dart
```

Một lệnh này làm hết: `flutter build macos --release` (universal) → lưu symbol rồi strip → build remote server → ghép `servers.json` vào app → ký lại → `ditto --arch` tách 2 bản → làm `.dmg` → đánh dấu notarize → đóng `.zip` cho auto-update → **mở thử mỗi app thật một lần**.

Sản phẩm trong `build/installers/`:

```
BaoCode-<version>-arm64.dmg      # Apple silicon, cài mới
BaoCode-<version>-x64.dmg        # Intel, cài mới
BaoCode-<version>-mac-arm64.zip  # 2 bản này app dùng để tự cập nhật
BaoCode-<version>-mac-x64.zip
build/remote/<VERSION>/          # remote server đã gzip, upload kèm release
```

## Cờ hay dùng

| Lệnh | Ý nghĩa |
| --- | --- |
| `dart run tool/build_macos.dart` | build + đóng gói đầy đủ |
| `... --skip-build` | chỉ đóng gói từ `.app` đã build (fail nếu version trong `.app` khác `pubspec.yaml`) |
| `... --build-only` | chỉ build app, chưa đóng gói — CI dùng cặp `--build-only` → đợi artifact remote → `--skip-build` ([release.yml#L223](file:///c:/PROJECTS/baocode/.github/workflows/release.yml#L223-L234)) |
| `... --remote-built` | build app, lấy remote server sẵn ở `build/remote/` |
| `... --remote-release [VERSION]` | lấy remote server đã publish thay vì tự build (máy local hay bị lệch `VERSION`) |
| `... --channel` | bản channel, tên file hậu tố `-channel` |

## Ký và notarize

Cần env (không có thì ký **ad hoc**, chỉ mở được đúng trên máy build — máy khác Gatekeeper báo "BaoCode is damaged"):

```sh
export BAOCODE_MACOS_SIGN_IDENTITY='Developer ID Application: <name> (<team>)'
export BAOCODE_NOTARY_KEY=/path/to/APIKey.p8
export BAOCODE_NOTARY_KEY_ID=...
export BAOCODE_NOTARY_ISSUER=...
```

## Lưu ý cho máy hiện tại

Bạn đang ở Windows, nên script này chặn ngay ([build_macos.dart#L116](file:///c:/PROJECTS/baocode/tool/build_macos.dart#L116-L120)). Muốn có `.dmg` mà không cần máy Mac thì đẩy qua CI:

```sh
git tag test-<version> && git push origin test-<version>   # bản thử, không thành release chính thức
# hoặc chạy manual:
gh workflow run release.yml -f editions=standard
```

rồi tải artifact `installers-macos*` (`build/installers/BaoCode-*.dmg`). CI manual/tag `test-*` chỉ ký ad hoc vì key nằm ở environment `release`.