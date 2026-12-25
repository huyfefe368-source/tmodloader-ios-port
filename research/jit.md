# JIT và .NET runtime trên iOS ARM64: cổng kiểm chứng G2

**Trạng thái: NO-GO cho yêu cầu native managed JIT trên iPhone stock qua IPA sideload thông thường, với các runtime chính thức hiện đã kiểm tra.** GO cho việc xây dựng scaffold và diagnostic phát triển được ký theo quy trình chuẩn. Chưa có iPhone vật lý hay bản IPA đã chạy để kiểm chứng trong dự án này. Không xem AOT, interpreter, chạy trên simulator hoặc build thành công là bằng chứng JIT.

## 1. Phân biệt các khái niệm

| Khái niệm | Thực chất | Có đạt yêu cầu JIT của dự án? |
|---|---|---|
| JIT | Runtime thực sự biên dịch IL thành mã máy ARM64 khi ứng dụng đang chạy | Có, nếu được nền tảng/runtime hỗ trợ hợp lệ và kiểm chứng trên thiết bị thực |
| AOT | IL được biên dịch thành mã máy trước khi triển khai | Không |
| ReadyToRun (R2R) | Mã native được chuẩn bị trước cho một phần/toàn bộ tổ hợp assembly | Không, trừ khi có bằng chứng JIT native thực sự riêng biệt |
| Interpreter | Runtime diễn giải IL mà không biên dịch thành mã máy mới | Không |
| Dynamic-code support | Runtime có thể hỗ trợ một số thao tác/code động ở tầng managed | Không tự chứng minh JIT native |
| Sideload hợp lệ | Cài một bản app được ký/provision đúng qua kênh Apple cho phép | Không tự cấp quyền native JIT |

## 2. Chính sách của nền tảng

- Apple mô tả việc hạn chế trang bộ nhớ vừa ghi được vừa thực thi được, việc ký mã thực thi và kiểm thư viện được nạp. Đây là các kiểm soát bảo mật của nền tảng, không phụ thuộc vào việc dùng C#, C++, Swift hay chọn một runtime khác. [Security of runtime process](https://support.apple.com/guide/security/security-of-runtime-process-sec15bfe098e/web), [App code signing process](https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web).
- Xcode/Developer Mode là đường phát triển chính thức để cài, chạy và debug ứng dụng phát triển của chính mình trên thiết bị. Apple yêu cầu người sở hữu thiết bị xác nhận; hướng dẫn này không công bố một quyền JIT native tổng quát cho bất kỳ IPA trò chơi nào. [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device), [Run on physical devices](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices), [Distribute to development devices](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices).
- Tùy chọn JIT được đề cập trong Hardened Runtime dành cho macOS không thể suy ra cho iOS. Những khả năng dành cho browser engine thay thế có phạm vi, điều kiện và mục đích riêng; không phải giải pháp cho một trò chơi. [Hardened Runtime](https://developer.apple.com/documentation/xcode/configuring-the-hardened-runtime), [Apple alternative browser engines](https://developer.apple.com/support/alternative-browser-engines/).
- Kênh phân phối thay thế (nếu thiết bị/khu vực đáp ứng điều kiện) vẫn là chính sách phân phối, không phải quyền thực thi mã tùy ý. Quy định App Store về ứng dụng tải và thực thi mã mở rộng chức năng cần được xem xét riêng nếu phát hành App Store, khác với kiểm tra bản phát triển. [Apple app distribution](https://developer.apple.com/documentation/technologyoverviews/distribution), [App Review Guidelines, mục 2.5.2](https://developer.apple.com/app-store/review/guidelines/).

**Không triển khai** jailbreak, entitlement không hợp lệ, thay đổi chữ ký/trust hay vô hiệu hóa cơ chế bảo mật. Không dùng browser entitlement cho game. Không yêu cầu người dùng tắt các bảo vệ để đạt một kết quả thử nghiệm.

## 3. Runtime .NET chính thức

### Mono truyền thống trên iOS (.NET 10 và trước)

Microsoft tài liệu hóa Mono iOS bằng AOT và interpreter. Một số phương thức runtime-generics hoặc dynamic managed IL có thể được interpreter xử lý, nhưng không biến interpreter thành JIT. Reflection.Emit không chạy được trên cấu hình chỉ AOT; tính năng managed động có thể khác khi có interpreter. Tài liệu Microsoft đặc biệt phân biệt iOS device và simulator ARM64 (không sinh native code động), so với simulator x64 có JIT. Vì thế kết quả x64 simulator, Linux hoặc Windows không thể dùng làm bằng chứng cho iPhone ARM64. [Mono interpreter limitations](https://learn.microsoft.com/en-us/dotnet/maui/macios/interpreter?view=net-maui-10.0), [Mono AOT design](https://github.com/dotnet/runtime/blob/main/docs/design/mono/aot.md).

### CoreCLR trên iOS (.NET 11, theo tài liệu chính thức hiện có)

CoreCLR desktop có JIT, nhưng không được suy diễn sang CoreCLR iOS device. Microsoft nói rõ các target Apple CoreCLR trên thiết bị không dùng JIT; tổ hợp R2R và interpreter xử lý code chưa biên dịch. Debug/release có cấu hình khác về dữ liệu chuẩn bị trước, nhưng cả hai không đáp ứng yêu cầu native managed JIT. [Runtimes and compilation](https://learn.microsoft.com/en-us/dotnet/maui/deployment/runtimes-compilation), [.NET 11 macios release notes](https://github.com/dotnet/macios/wiki/.NET-11-release-notes).

### NativeAOT

NativeAOT không JIT hoặc interpreter và có các giới hạn về dynamic assembly loading, sinh mã runtime như Reflection.Emit, và trimming. Không mặc định tương thích một mod loader desktop cần tải mod assembly linh hoạt, reflection, detour hoặc patch runtime. Phải đối chiếu từng API thực tế của phiên bản tModLoader đích; giả định chạy được toàn bộ mod không được xem là chứng minh. [Native AOT deployment/limitations](https://learn.microsoft.com/en-us/dotnet/core/deploying/native-aot/), [Native AOT security](https://learn.microsoft.com/en-us/dotnet/core/deploying/native-aot/security).

Kết luận cho G2: **không có cấu hình chính thức được các tài liệu đã xem xác nhận cung cấp JIT native tổng quát cho trò chơi .NET trên iOS device.** Retarget tModLoader sang phiên bản .NET khác, chuyển Mono thành CoreCLR, hay bật interpreter không giải quyết yêu cầu cứng này.

## 4. Kiến trúc và quy trình dev hợp lệ

- Target device: `ios-arm64`. Simulator là target khác: `iossimulator-arm64` hoặc `iossimulator-x64`. Không tự đổi nhãn binary Linux ARM64, macOS ARM64 hay simulator thành iOS device. [RID catalog](https://learn.microsoft.com/en-us/dotnet/core/rid-catalog).
- Native dependency cần đúng iOS SDK/ABI, bản build riêng cho device (và simulator nếu cần), code signing/provisioning chuẩn. FNA/SDL, đồ họa, âm thanh và native detours là những cổng tương thích khác, không được kết luận từ G2.
- Chuẩn bị Mac chạy Xcode phù hợp, tài khoản/development team và thiết bị iPhone của người thử; dùng ký phát triển và chuẩn provisioning trong Xcode, thiết bị được ghép hợp lệ; người dùng xác nhận Developer Mode nếu cần. Tài liệu [MAUI iOS CLI](https://learn.microsoft.com/en-us/dotnet/maui/ios/cli), [Apple Xcode system requirements](https://developer.apple.com/xcode/system-requirements/), [Microsoft Xcode requirements](https://learn.microsoft.com/en-us/dotnet/ios/troubleshooting/xcode-requirement).
- Ghim SDK/workload theo đúng bản Xcode thực tế, không đoán "latest". Ví dụ các release macios công bố support Xcode 27.2 với các họ workload .NET 10 (SDK 10.0.405, workload set 10.0.405.1) và .NET 11 (iOS workload 27.2.11078); đây là ví dụ mốc phiên bản, không buộc cài nếu máy đang có Xcode khác. Xcode 27.2 có yêu cầu hệ điều hành Mac riêng. Dùng bảng tương thích đúng thời điểm và xác nhận cặp version trước khi build. [Official macios releases](https://github.com/dotnet/macios/releases), [Apple Xcode requirements](https://developer.apple.com/xcode/system-requirements/).
- Windows/Linux hoặc CI có thể chạy host tests và chuẩn bị code; không thay cho môi trường ký/phát triển iOS phù hợp hay kiểm tra iPhone thực. Unsigned compile artifact không phải IPA sẵn sàng cài.

## 5. Diagnostic phát triển vô hại

Dùng app mẫu độc lập, mã do dự án tự viết, không nạp code không tin cậy, game binaries, key, mod hoặc dylib bên ngoài. Khi app managed thật sự chạy, hiển thị/log các thông tin đọc được:

```csharp
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

Console.WriteLine($"RID={RuntimeInformation.RuntimeIdentifier}");
Console.WriteLine($"Arch={RuntimeInformation.ProcessArchitecture}");
Console.WriteLine($"Runtime={RuntimeInformation.FrameworkDescription}");
Console.WriteLine($"iOS={OperatingSystem.IsIOS()}");
Console.WriteLine($"DynamicCodeSupported={RuntimeFeature.IsDynamicCodeSupported}");
Console.WriteLine($"DynamicCodeCompiled={RuntimeFeature.IsDynamicCodeCompiled}");
Console.WriteLine($"Static baseline={19 + 23}");
```

Nguồn API: [IsDynamicCodeSupported](https://learn.microsoft.com/en-us/dotnet/api/system.runtime.compilerservices.runtimefeature.isdynamiccodesupported), [IsDynamicCodeCompiled](https://learn.microsoft.com/en-us/dotnet/api/system.runtime.compilerservices.runtimefeature.isdynamiccodecompiled).

- Chạy bản dev ký chuẩn bằng Xcode lên **thiết bị vật lý đã được người dùng cho phép**, ghi rõ thiết bị/OS/build, Xcode, SDK/workload, runtime, commit/phiên bản app, target device và hai giá trị cờ. Không ghi serial, token hoặc thông tin signing vào log chia sẻ.
- So sánh một lần Xcode Run với bản cùng cấu hình chạy độc lập từ Home Screen/đóng và mở lại bình thường. Không làm bước nào nhằm thay đổi chính sách thực thi của thiết bị. Nếu không có thiết bị hay Mac thì đánh dấu “NOT TESTED”, không thay bằng simulator.
- `Static baseline=42` chỉ chứng minh một phép toán managed hoạt động. `IsDynamicCodeSupported=true` không chứng minh native JIT. `IsDynamicCodeCompiled=false` không đạt yêu cầu native JIT. `IsDynamicCodeCompiled=true` nếu được báo cũng chỉ là thông tin runtime, không đủ để xác nhận G2 độc lập.
- Không sinh executable memory, không kiểm thử vượt quyền, không dùng chương trình debug để đổi trạng thái bảo vệ. Diagnostic chỉ quan sát khả năng mà nền tảng/runtime hỗ trợ hợp lệ.
- Nếu về sau có tài liệu chính thức xác nhận game runtime có thể JIT thật trên iOS và có quy trình hợp lệ được hỗ trợ, cần bằng chứng độc lập từ instrumentation/profiling được hỗ trợ cho runtime đó, một phép tính managed do dự án tự viết được biên dịch native trong phiên chạy, và kết quả lặp lại sau cold launch. Chỉ số flag/ảnh màn hình/hiệu năng suy đoán đều chưa đủ.
- Nếu một khả năng chỉ có ở phiên phát triển/debug, không gọi nó là native JIT có thể phân phối. Yêu cầu standalone IPA cần chạy thực tế dưới quy trình phát triển/phân phối chính thức đã được tài liệu hóa **không phụ thuộc vào debugger**.

## 6. Ma trận quyết định

| Kiểm tra | Kết quả hiện tại | Hành động |
|---|---|---|
| Source-only / scaffold iOS | GO về mặt phương án | Theo G0–G1; không hứa playable |
| Probe managed trên desktop | Có thể kiểm tra host | Ghi host; không suy diễn G2 |
| Compile simulator / device | Chưa phải cài/chạy | Ghi đúng architecture/SDK |
| Development-signed app trên iPhone | Chưa kiểm chứng trong dự án | Chỉ test bằng Xcode chuẩn, có Mac/thiết bị và đồng ý |
| JIT native .NET runtime chính thức trên stock iOS | NO-GO theo tài liệu hiện tại | Giữ G2 BLOCKED |
| Standalone sideload IPA JIT cho người chơi | NO-GO theo tài liệu hiện tại | Không quảng cáo IPA chơi được |
| AOT/interpreter thay thế | Có cơ hội nghiên cứu, tính tương thích/performance chưa biết | Chỉ xem xét nếu người dùng **đổi yêu cầu bắt buộc JIT** |
| Tải mod, chạy game, FPS, ổn định | Chưa kiểm chứng | G3+ yêu cầu nguồn/giấy phép hợp lệ, kiểm tra thật |

**Điều kiện mở lại G2:** nền tảng + runtime chính thức có đường hỗ trợ game JIT hợp lệ; đúng target device; test thực có bằng chứng biên dịch native (không AOT/interpreter); chạy độc lập và lặp lại; quyền/giấy phép đầy đủ. Chưa đạt G2 không tuyên bố port hoàn chỉnh, không đổi tiêu chí thành “có dynamic managed code”. Có thể xây dựng nền móng nghiên cứu và touch/renderer thử nghiệm độc lập; app diagnostic không phải tModLoader đã port.
