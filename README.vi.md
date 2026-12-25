# tModLoader iOS — dự án thử nghiệm độc lập

**Chưa phải bản tModLoader chơi được.** Mục tiêu là port tModLoader desktop cho iPhone ARM64, có JIT native thật và điều khiển cảm ứng. Dự án không thuộc nhóm tModLoader hoặc Re-Logic.

- Repo chỉ chứa mã nguồn do dự án tự viết, nghiên cứu upstream và các bài kiểm thử.
- Không kèm Terraria, tài nguyên game, file mod, mã nguồn game độc quyền, tài khoản hay khóa ký.
- GitHub Actions dùng Xcode/macOS để build thử nghiệm. Artifact chưa ký chỉ là kết quả biên dịch, không chứng minh cài đặt được hoặc có JIT.
- Bản .NET iOS chính thức không dùng native JIT trên thiết bị. Nếu phép kiểm tra chưa chứng minh có JIT thực, không được ghi là đã chạy tModLoader; không dùng interpreter/AOT thay thế tiêu chí JIT của dự án.

Terraria gốc mới nhất là 1.4.6.2. tModLoader stable vẫn dựa trên 1.4.4.9; nhóm upstream đang phát triển [1.4.5/1.4.6](https://github.com/tModLoader/tModLoader/issues/5607). Bản stable chỉ là mốc tương thích ban đầu.

## Tiến triển kỹ thuật

- Launcher nhập thư mục hoặc ZIP cá nhân, kiểm tra dữ liệu cục bộ; chưa hỗ trợ RAR.
- [Renderer FNA3D](graphics/native-render-probe/README.md) đã xuất khung hình Vulkan thật và đọc 3 điểm ảnh đúng trên Linux; chưa xác minh iOS/MoltenVK.
- [Công cụ build desktop riêng](research/owned-desktop-build.md) dùng file game do chủ sở hữu cung cấp; chưa chạy build game thực tế.
- Kiểm thử giao tiếp giữa các assembly .NET và API native công khai, không chứng minh JIT.

## Các bước còn phải vượt qua

1. Build app iOS và kiểm thử mô-đun cảm ứng, runtime trên máy phát triển.
2. Kiểm chứng JIT native trên iPhone thật bằng runtime được hỗ trợ và phép kiểm tra độc lập.
3. Dùng đầu vào Terraria desktop hợp pháp đúng phiên bản, giữ nguyên xác minh quyền sử dụng; port FNA/SDL, vòng đời ứng dụng, audio và lưu dữ liệu.
4. Chạy chính tModLoader đến menu thật, nạp một mod thử nghiệm, tạo/lưu/mở lại thế giới.
5. Đo hiệu năng trên thiết bị thật và kiểm tra mod tương thích.

Xem [README tiếng Anh](README.md), [nghiên cứu upstream](research/upstream.md) và [điều kiện JIT](research/jit.md).
