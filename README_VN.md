# BaoCode
<a href="https://trendshift.io/repositories/289180?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-289180" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/289180/daily?language=Dart" alt="baocode-dev%2Fbaocode | Trendshift" width="250" height="55"/></a>

[English](README.md) · [简体中文](README_CN.md) · [日本語](README_JA.md) · [Français](README_FR.md) · [Español](README_ES.md) · **Tiếng Việt**

**Nền tảng điều khiển mã nguồn mở dành cho Antigravity & [Claude Code](https://github.com/anthropics/claude-code). Xây dựng cho trải nghiệm tối ưu nhất.**

Không chỉ là giao diện 360 FPS sắc nét đến từng chi tiết: điều khiển từ xa trên nhiều máy tính, tiếp nối phiên làm việc từ điện thoại, tối ưu sâu cho Windows, điều khiển trình duyệt nhanh hơn 10×, trình soạn thảo mã nguồn đầy đủ, kết nối mọi API tùy chỉnh, thống kê mức sử dụng, điều phối hội thoại và Bots.

[Trang web](https://baocode.dev) · [Tải xuống](https://baocode.dev/download) · [Nhật ký thay đổi](https://baocode.dev/changelog)

![BaoCode ở chế độ Agent: các agent chạy trên nhiều máy, một cuộc hội thoại đang hoạt động và thống kê sử dụng](https://baocode.dev/readme/agent.webp)

![BaoCode ở chế độ IDE: cây thư mục và trình soạn thảo cùng khung hội thoại ngay bên cạnh](https://baocode.dev/readme/ide.webp)

![Những gì BaoCode làm được: hiển thị 360 FPS, điều khiển từ xa và SSH toàn diện, trình duyệt, mọi mô hình AI, Windows, mức sử dụng và chi phí](https://baocode.dev/readme/features-en.webp)

## Không phát minh lại bánh xe, chỉ làm những gì thực sự hiệu quả

Các agent ngày nay vốn đã đủ thông minh; BaoCode chỉ bổ sung đúng những gì chúng còn thiếu. Dùng được ngay lập tức, không cần học lại từ đầu, và mang lại cảm giác tự nhiên đúng như lẽ ra phải có.

**Chuyển giao ngữ cảnh liền mạch.** Duy trì xuyên suốt một cuộc hội thoại giữa Antigravity, Claude Code và bất kỳ mô hình tùy chỉnh nào mà không cần giải thích lại ngữ cảnh — đồng thời tiếp tục ngay lập tức trên máy tính để bàn, máy chủ và điện thoại. BaoCode chạy trực tiếp Antigravity hoặc Claude Code bạn đã cài sẵn, giữ nguyên thiết lập và phiên đăng nhập của bạn; nếu chưa cài cả hai, agent tích hợp sẵn của BaoCode vẫn đọc cùng cấu hình đó và chạy trên bất kỳ nhà cung cấp mô hình nào bạn thêm vào.

**Một cuộc hội thoại điều phối tất cả.** Không cần bảng vẽ luồng phức tạp. Thông qua MCP tích hợp sẵn, cuộc hội thoại chính sẽ trực tiếp điều khiển các phiên làm việc và subagent khác, kể cả trên các máy chủ từ xa; chỉ cần mô tả một luồng công việc phức tạp một lần, hoặc lưu thành skill để tái sử dụng.

## Tính năng

### Hiển thị gốc 360 FPS trên GPU

Không Electron, không DOM reflow. BaoCode là ứng dụng native vẽ giao diện trực tiếp trên GPU: luồng token tốc độ cao bắt kịp tần số quét màn hình, thao tác cuộn mượt mà theo tay và tự động giảm tải khi ở trạng thái chờ.

| | BaoCode | VS Code | Cursor |
| --- | --- | --- | --- |
| Thời gian khởi động | ≈ 0.18 giây | ≈ 2–3 giây | ≈ 2–3 giây |
| Bộ nhớ (1 cửa sổ chờ) | ≈ 120 MB | ≈ 970 MB | ≈ 1.9 GB |
| Số tiến trình (1 cửa sổ) | 2 | 8 | 13 |
| Dung lượng tải về (Windows) | ≈ 26 MB | ≈ 244 MB | ≈ 214 MB |

### Điều khiển từ xa & SSH toàn diện

Kết nối vào bất kỳ máy chủ Linux, macOS hay Windows nào bằng chính môi trường của máy đó, đồng thời bắc cầu trực tiếp về máy cá nhân của bạn: chiếc điện thoại Android cắm qua cổng USB-C, trình duyệt Chrome cục bộ hay các cổng mạng (port) trên máy bạn. Cửa sổ làm việc nằm trên máy bạn; còn tệp tin, Git, tìm kiếm, terminal, language server và các agent chạy trực tiếp trên máy chủ. Trên Windows, các bản phân phối WSL cũng được mở theo cách tương tự.

### Điều khiển trình duyệt nhanh hơn 10×

Với tiện ích mở rộng BaoCode (Chrome, Edge, Brave, Arc), các agent thao tác trực tiếp ngay trên trình duyệt đang đăng nhập của bạn thay vì phải lặp đi lặp lại việc chụp ảnh màn hình mù quáng: thao tác chính xác như bút cảm ứng, đọc trạng thái React và Vue, theo dõi WebSocket, đặt breakpoint mã nguồn và đo hiệu năng ở mức 1 ms. Agent chỉ thấy các tab bạn chủ động chia sẻ, và mọi dữ liệu đều ở lại trên máy tính của bạn.

### Hỗ trợ mọi mô hình AI

DeepSeek, Kimi, ChatGPT, Gemini cùng các mô hình hàng đầu khác, cũng như các nền tảng như OpenRouter và Ollama đều có thể cắm vào dùng ngay. BaoCode tự động chuyển đổi từng giao thức (Anthropic Messages, OpenAI Chat Completions và Responses, Codex, Gemini) qua proxy cục bộ mà không đụng chạm tới `~/.claude`, giúp mọi mô hình hoạt động ổn định ngay từ đầu. Các khóa API được lưu an toàn trong keychain của hệ thống.

### Thống kê mức sử dụng và chi phí

Theo dõi chính xác token đi về đâu: input, output, cache read/write, tỷ lệ cache hit và số tiền bạn đã tiết kiệm được. Bảng giá tuân theo đúng quy tắc của từng nhà cung cấp, bao gồm cả khung giờ cao điểm/thấp điểm, ngày lễ và định giá theo bậc ngữ cảnh.

### Tối ưu cho Windows

[bash.exe](https://github.com/baocode-dev/bash-exe) xóa bỏ các khác biệt nền tảng trên Windows để hoạt động gần giống WSL, đồng thời giao diện được render qua GPU bằng Skia mượt mà không kém gì trên macOS. Hỗ trợ cả x64 và Arm64.

### Trên điện thoại, cùng một phiên làm việc

Toàn bộ các phiên làm việc trực tiếp, màn hình điều khiển từ xa, phân tích ngữ cảnh 400K, hạn mức mô hình và máy chủ từ xa đều được đồng bộ nguyên bản lên iOS và Android. Ghép nối bằng mã QR; kết nối được mã hóa đầu cuối, truyền trực tiếp qua mạng LAN hoặc qua máy chủ chuyển tiếp (relay) của BaoCode.

### Trình soạn thảo mã nguồn hoàn chỉnh

Tích hợp sẵn trình soạn thảo (Monaco được port sang Flutter), terminal và Source Control kèm biểu đồ commit, hỗ trợ language server cùng bộ phím tắt của VS Code, IntelliJ, Sublime và Atom. Các agent có thể tự soạn commit message giúp bạn. Theme VS Code của bạn sẽ đồng bộ màu sắc cho cả trình soạn thảo, khung hội thoại và thanh bên.

### Và nhiều hơn nữa

- **Giữ lại hoặc Hoàn tác (Keep / Undo)** từng thay đổi do agent thực hiện trên từng tệp; các điểm khôi phục (checkpoint) được lưu trong thư mục dữ liệu riêng của BaoCode, không bao giờ làm bẩn `.git` của dự án.
- **Mục tiêu (Goals).** Gõ `/goal` kèm điều bạn muốn hoàn thành, agent sẽ tự tiếp tục làm việc cho đến khi đạt được mục tiêu.
- **Khung nhập liệu đa phương tiện.** Đoạn mã sao chép từ trình soạn thảo sẽ tự động chèn thành tham chiếu kèm tên tệp và số dòng; ảnh dán vào hoặc tệp kéo thả sẽ nằm đúng vị trí bạn đặt trong câu.
- **Plugins, MCP server, skills,** subagents, rules, commands và hooks tập trung tại một nơi, áp dụng chung cho cá nhân hoặc riêng cho từng dự án.
- **Thông báo** khi agent cần bạn xác nhận hoặc đã hoàn thành công việc. Kể cả khi đóng cửa sổ, các agent vẫn tiếp tục chạy ngầm trên thanh menu hoặc khay hệ thống.
- **Tự động cập nhật** âm thầm trong nền, cập nhật thủ công hoặc tắt hoàn toàn tùy ý.

## Yêu cầu hệ thống

- **Máy tính:** macOS 12 trở lên (Apple silicon hoặc Intel), Windows 10 trở lên (x64 hoặc Arm64), hoặc Linux: Ubuntu 22.04 trở lên và các bản phân phối dựa trên Debian khác (x64 hoặc arm64).
- **Điện thoại:** Android 7.0 trở lên, hoặc iOS 15 trở lên (bản beta trên TestFlight), ghép nối với BaoCode trên máy tính.
- **Tiện ích mở rộng trình duyệt:** Chrome, Edge, Brave hoặc Arc trên macOS hoặc Windows.
- Antigravity hoặc [Claude Code](https://github.com/anthropics/claude-code) nếu bạn đã có sẵn; nếu không, bạn có thể thêm bất kỳ nhà cung cấp mô hình AI nào.

Tất cả đều có sẵn tại [trang tải xuống](https://baocode.dev/download).

## Tự biên dịch từ mã nguồn

BaoCode là một ứng dụng Flutter (Dart SDK `^3.13.4`).

```sh
flutter pub get
flutter run -d macos        # hoặc: flutter run -d windows
```

Để biên dịch bản phát hành vào thư mục `build/installers/`:

```sh
dart run tool/build_macos.dart            # BaoCode-<version>-{arm64,x64}.dmg và BaoCode-<version>-mac-{arm64,x64}.zip
dart run tool/build_windows.dart          # BaoCode-<version>-setup.exe (cần cài Inno Setup)
flutter build linux --release && sh tool/package_linux_deb.sh   # BaoCode-<version>-linux-{amd64,arm64}.deb và .tar.gz, trên Ubuntu
dart run tool/build_remote_server.dart    # máy chủ SSH remote dành cho Linux, macOS và Windows
```

Bộ kiểm thử đầy đủ chạy khá lâu; hãy chỉ chạy kiểm thử cho phần bạn thay đổi, ví dụ: `flutter test test/update`.

Các bản phát hành được CI tự động biên dịch và xuất bản khi đẩy tag `v*`; chi tiết về phiên bản, ký mã nguồn và nơi phát hành nằm trong [docs/release.md](docs/release.md). Xem thêm tại [docs/](docs): [tự động cập nhật](docs/auto-update.md), [SSH remote](docs/ssh-remote.md), [Windows](docs/windows.md), [liên kết điện thoại](docs/mobile-link.md) (một số tài liệu viết bằng tiếng Trung).

## Cấu trúc mã nguồn

| Đường dẫn | Mô tả |
| --- | --- |
| [lib/](lib) | Mã nguồn ứng dụng chính |
| [packages/bao_agent](packages/bao_agent) | Agent tích hợp sẵn, giao tiếp theo giao thức stream-json của Claude Code |
| [packages/bao_editor](packages/bao_editor) | Monaco được port sang Flutter: trình soạn thảo, tô sáng cú pháp, theme và phím tắt VS Code |
| [packages/bao_xterm](packages/bao_xterm) | Bản port Dart của xterm.js |
| [packages/bao_pty](packages/bao_pty), [bao_conpty](packages/bao_conpty) | Pseudo terminal cho Dart: forkpty trên macOS và Linux, ConPTY trên Windows |
| [packages/bao_remote](packages/bao_remote) | Máy chủ điều khiển từ xa qua SSH |
| [packages/bao_link](packages/bao_link), [bao_iroh](packages/bao_iroh) | Kết nối với điện thoại: ghép nối QR, kết nối mã hóa đầu cuối qua iroh |
| [packages/bao_markdown](packages/bao_markdown) | Trình soạn thảo Markdown hiển thị trực tiếp khi gõ |
| [packages/bao_websearch](packages/bao_websearch) | Tìm kiếm web cho mọi mô hình mà không cần Search API |
| [browser_extension/](browser_extension) | Tiện ích mở rộng trình duyệt |
| [macos/](macos), [windows/](windows), [linux/](linux) | Trình chạy native trên từng hệ điều hành |
| [tool/](tool) | Các script biên dịch, đóng gói và phát hành |
| [site/](site) | Trang web [baocode.dev](https://baocode.dev) |
| [docs/](docs) | Tài liệu thiết kế |

## Phản hồi

Rất hoan nghênh các đóng góp ý kiến qua [Issues](https://github.com/baocode-dev/baocode/issues). Khi tốc độ tạo mã nguồn ngày nay đã bùng nổ, điều chúng tôi cần nhất là ý tưởng và kết quả kiểm chứng từ bạn — vì vậy pull request công khai đã được đóng và chúng tôi không còn nhận đóng góp mã nguồn từ bên ngoài.

## Chính sách ký mã nguồn

Dịch vụ ký mã nguồn miễn phí được cung cấp bởi [SignPath.io](https://signpath.io/), chứng chỉ bởi [SignPath Foundation](https://signpath.org/).

- **Người commit và duyệt mã:** [baocode-dev Owners](https://github.com/orgs/baocode-dev/people?query=role%3Aowner) (`@leookun`, `@kun6687`)
- **Người phê duyệt:** [baocode-dev Owners](https://github.com/orgs/baocode-dev/people?query=role%3Aowner) (`@leookun`, `@kun6687`)
- **Chính sách quyền riêng tư:** Chương trình này sẽ không gửi bất kỳ thông tin nào tới các hệ thống mạng khác trừ khi có yêu cầu cụ thể từ người dùng hoặc người cài đặt/vận hành. Xem chi tiết tại các trang [Chính sách ký mã nguồn](https://baocode.dev/code-signing), [Quyền riêng tư tiện ích trình duyệt](https://baocode.dev/browser-privacy) và [Quyền riêng tư ứng dụng di động](https://baocode.dev/mobile-privacy) để biết thêm về các nhà cung cấp mô hình AI do người dùng cấu hình và các dịch vụ tùy chọn.

## Giấy phép

BaoCode được phát hành theo giấy phép [GNU General Public License v3.0](LICENSE)
(GPL-3.0-only). Các gói trình soạn thảo và terminal trong [packages/](packages)
(bao_editor, bao_xterm, bao_pty) sử dụng giấy phép MIT. Các thành phần bên thứ ba
giữ nguyên giấy phép riêng của chúng, được đặt ngay cạnh trong cây mã nguồn.

BaoCode là một dự án độc lập, không liên kết và không được bảo trợ bởi
Anthropic hay Google.