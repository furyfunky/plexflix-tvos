# PlexFlix Apple TV (tvOS Native)

Ứng dụng native **SwiftUI + MPVKit (Metal/MoltenVK + VideoToolbox + libass + libdovi)** cho **Apple TV 4K**, kết nối trực tiếp vào máy chủ **PlexFlix** (`http://192.168.1.24:8192` / NAS / Tailscale).

## Tính năng nổi bật (tương đương & tối ưu riêng cho Apple TV 4K)
- **Giao diện Liquid-Glass chuẩn Apple TV:** Thanh điều hướng trái thu gọn (`Tìm kiếm`, `For You`, `Chính Kịch`, `Khám phá`, `Phim Lẻ`, `Phim Bộ`, `Lưu & List`, `Tác vụ`, `Cài đặt`) + thanh lọc nổi `Tất cả · Có sẵn · Chưa có · 4K`.
- **Direct Play 4K HDR10 / Dolby Vision / MKV / DTS / TrueHD:** Nhân `MPVKit` (`vo=gpu-next`, `MoltenVK`, `VideoToolbox`, `libass`, `libdovi`) kết hợp `AVDisplayManager` của Apple TV với 3 chế độ:
  - **`60Hz`** (Direct Play 4K HDR gốc, không chớp đen màn hình HDMI).
  - **`Auto Hz`** (tự khớp tần số quét 24/50/60Hz & HDR theo phim qua `AVDisplayCriteria`).
  - **`⚡ 60fps`** (nội suy 60fps thật qua máy chủ MiniPC Intel VAAPI).
- **Tối ưu cho Siri Remote & phim Hoa ngữ/4K:**
  - Tạm dừng **không làm tối màn hình**, tua nhanh khi đang phát không hiện thanh tiến độ che chữ, tua từng bước kèm **ảnh xem trước 10 giây** khi tạm dừng.
  - Bấm **Xuống** mở thanh menu kính mờ (`Phụ đề` tự focus), tuỳ chỉnh **vị trí phụ đề sát đáy 1%** (nằm gọn dưới viền đen 2.40:1 / dưới phụ đề cứng tiếng Trung), cỡ chữ, màu, nền, viền, **lệch giờ ±0.5s / ±0.1s** trực tiếp không cần tải lại phim.
  - Tự chọn & nhớ Audio/Phụ đề theo bộ phim (`/api/track-prefs`), Skip Intro/Credits, đếm ngược 10s tập tiếp theo, đồng bộ tiến độ 2 chiều về Plex, Stats for Nerds.
- **Đa phụ đề Trung + Pinyin + Việt:** phim có cả phụ đề tiếng Trung và tiếng Việt (dạng chữ) có thêm lựa chọn này trong menu `Phụ đề`: chữ Trung ở trên, pinyin ngay dưới từng từ, tiếng Việt ở dòng cuối; dùng chung vị trí, cỡ chữ, màu, nền, viền và lệch giờ đã chỉnh.
- **Đầy đủ Studio NAS & Ser7 GPU ngay trên TV:** Tải phim về `Funky_NAS`, tạo Thuyết minh Việt trên `Ser7 2× RTX 5060 Ti` (có nút thử Tập 1 kiểm giọng trước), theo dõi tiến độ & log trong **Trung tâm Tác vụ**.

## Build `.ipa` miễn phí (0đ, không cần máy Mac)
1. Tạo 1 repository **Public** trên GitHub (ví dụ `plexflix-tvos`) — mã nguồn sạch không chứa token hay mật khẩu Plex.
   *(Tuỳ chọn: nếu muốn app tự dò thêm IP Tailscale mà không lộ IP trong repo public, thêm GitHub Actions Secret `PLEXFLIX_SERVERS_JSON` = `["http://192.168.1.24:8192","http://192.168.1.13:8192","http://100.x.x.x:8192"]`).*
2. Push thư mục `tvos/` này lên nhánh `main` của GitHub.
3. GitHub Actions (`macos-26`) tự động chạy **XcodeGen → tải MPVKit → build `PlexFlix-AppleTV.ipa`** (~4–7 phút) và xuất bản tại tab **Releases** (`latest`).
4. Mở **`atvloadly`** (`http://192.168.1.24:5533`) → chọn Apple TV → tải file `PlexFlix-AppleTV.ipa` (hoặc thêm nguồn **GitHub Release** của repo để tự động cập nhật & tự gia hạn 7 ngày!).
