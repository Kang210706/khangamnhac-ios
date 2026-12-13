import 'app_strings.dart';

const String kLegalConsentVersion = '2026-01-01-vn-91-2025-qh15';
const String kDataControllerName = 'Nguyễn Trọng Khang (Khang Music)';
const String kPrivacySupportEmail = 'khang.nguyen.eng@gmail.com';
const String kPrivacyWebUrl = 'https://khangmusic-web.vercel.app/privacy';
const String kTermsWebUrl = 'https://khangmusic-web.vercel.app/terms';

class LegalSection {
  final String title;
  final String body;

  const LegalSection({
    required this.title,
    required this.body,
  });
}

String authPurposeSummary() => tr(
      'Khi đăng nhập hoặc tạo tài khoản Khang Cloud, ứng dụng xử lý email, tên hiển thị (auth), thư viện đồng bộ (bảng user_library: liked_songs, playlists, history, settings, followedArtists) và lịch sử phát nhạc (bảng play_history: video_id, title, artist, thumbnail_url, duration_seconds, played_at) trên Supabase để đồng bộ đa thiết bị và gợi ý nhạc cá nhân hóa. Bộ nhớ đệm, ảnh đại diện và nhạc tải ngoại tuyến chỉ lưu cục bộ trên thiết bị.',
      'When signing in or creating a Khang Cloud account, the app processes your email, display name (auth), synced library (user_library: liked_songs, playlists, history, settings, followedArtists), and playback history (play_history: video_id, title, artist, thumbnail_url, duration_seconds, played_at) on Supabase for cross-device sync and personalized recommendations. Audio/image cache, avatar, and offline downloads stay strictly on your device.',
    );

String consentCheckboxLabel() => tr(
      'Tôi đã đọc, hiểu rõ mục đích xử lý dữ liệu và đồng ý với Chính sách bảo mật & Điều khoản sử dụng theo Luật 91/2025/QH15 và Nghị định 356/2025/NĐ-CP.',
      'I have read, understood the data processing purposes, and consent to the Privacy Policy & Terms of Use under Law No. 91/2025/QH15 and Decree No. 356/2025/NĐ-CP.',
    );

List<LegalSection> privacyPolicySections() => [
      LegalSection(
        title: tr(
          '1. Cơ sở pháp lý & Bên kiểm soát dữ liệu',
          '1. Legal Basis & Data Controller',
        ),
        body: tr(
          'Chính sách này tuân thủ Luật Bảo vệ dữ liệu cá nhân số 91/2025/QH15 (có hiệu lực từ 01/01/2026) và Nghị định số 356/2025/NĐ-CP ngày 31/12/2025 (có hiệu lực từ 01/01/2026, thay thế Nghị định 13/2023/NĐ-CP).\n'
          '• Bên kiểm soát và xử lý dữ liệu cá nhân: $kDataControllerName.\n'
          '• Kênh liên hệ tiếp nhận yêu cầu quyền dữ liệu: $kPrivacySupportEmail.\n'
          '• Bản cập nhật chính sách áp dụng: $kLegalConsentVersion.',
          'This policy complies with Vietnam Personal Data Protection Law No. 91/2025/QH15 (effective 01/01/2026) and Decree No. 356/2025/NĐ-CP dated 31/12/2025 (effective 01/01/2026, replacing Decree 13/2023/NĐ-CP).\n'
          '• Data Controller: $kDataControllerName.\n'
          '• Privacy & Data Rights Contact: $kPrivacySupportEmail.\n'
          '• Active Policy Version: $kLegalConsentVersion.',
        ),
      ),
      LegalSection(
        title: tr(
          '2. Dữ liệu thu thập, lưu trữ & mục đích xử lý',
          '2. Collected Data, Storage & Processing Purposes',
        ),
        body: tr(
          'Khang Music chỉ xử lý dữ liệu tối thiểu phục vụ đúng tính năng bạn lựa chọn:\n'
          '• Tài khoản xác thực (Supabase Auth): Email và tên hiển thị (display_name) để đăng nhập và định danh phiên.\n'
          '• Thư viện đồng bộ đám mây (bảng user_library trên Supabase): liked_songs, playlists, history, settings, followedArtists để đồng bộ thư viện giữa Mobile và Desktop.\n'
          '• Lịch sử phát nhạc đám mây (bảng play_history trên Supabase): user_id, video_id, title, artist, thumbnail_url, duration_seconds, played_at để đồng bộ lịch sử nghe và gợi ý bài hát phù hợp.\n'
          '• Dữ liệu cục bộ trên thiết bị: Bộ nhớ đệm âm thanh/ảnh (cache), ảnh đại diện cá nhân (avatar) và tệp nhạc tải ngoại tuyến (downloads) chỉ lưu trên thiết bị của bạn, không tải lên máy chủ Khang Music.\n'
          '• Chúng tôi không bán hoặc chia sẻ dữ liệu cá nhân của bạn cho bên thứ ba vì mục đích quảng cáo.',
          'Khang Music processes only the minimum data needed for the features you enable:\n'
          '• Account Authentication (Supabase Auth): Email and display name for sign-in and session identity.\n'
          '• Cloud Library Sync (Supabase user_library): liked_songs, playlists, history, settings, and followedArtists for Mobile/Desktop synchronization.\n'
          '• Cloud Playback History (Supabase play_history): user_id, video_id, title, artist, thumbnail_url, duration_seconds, and played_at for sync and personalized recommendations.\n'
          '• On-Device Local Storage: Audio/artwork cache, profile avatar, and offline downloads stay exclusively on your device.\n'
          '• We never sell or share personal data with third parties for advertising.',
        ),
      ),
      LegalSection(
        title: tr(
          '3. Quyền của chủ thể dữ liệu & Thời hạn xử lý (Điều 5 NĐ 356/2025/NĐ-CP)',
          '3. Data Subject Rights & Statutory Timelines (Art. 5 Decree 356/2025/NĐ-CP)',
        ),
        body: tr(
          'Theo Khoản 1 Điều 4 Luật 91/2025/QH15 và Điều 5 Nghị định 356/2025/NĐ-CP, bạn có toàn quyền được biết, đồng ý, truy cập, chỉnh sửa, rút lại sự đồng ý, hạn chế xử lý, phản đối xử lý và yêu cầu xóa dữ liệu cá nhân:\n'
          '• 02 ngày làm việc: Phản hồi và hướng dẫn thủ tục ban đầu kể từ khi nhận đủ yêu cầu hợp lệ.\n'
          '• 10 ngày (tối đa 15 ngày nếu có bên xử lý / bên thứ ba): Cung cấp, cho xem hoặc chỉnh sửa dữ liệu cá nhân.\n'
          '• 15 ngày (tối đa 20 ngày nếu có bên xử lý / bên thứ ba): Rút lại sự đồng ý, hạn chế xử lý hoặc phản đối xử lý.\n'
          '• 20 ngày (tối đa 30 ngày nếu có bên xử lý / bên thứ ba): Xóa dữ liệu cá nhân.\n'
          '• Lưu ý về hiệu lực rút lại sự đồng ý: Việc rút lại sự đồng ý không có hiệu lực hồi tố đối với các hoạt động xử lý dữ liệu đã được thực hiện hợp pháp trước thời điểm rút lại.',
          'Under Art. 4(1) of Law 91/2025/QH15 and Art. 5 of Decree 356/2025/NĐ-CP, you have full rights to be informed, consent, access, rectify, withdraw consent, restrict, object, and delete personal data:\n'
          '• 02 working days: Initial response and procedural guidance upon valid request.\n'
          '• 10 days (max 15 days if third-party processors are involved): Provide, view, or rectify personal data.\n'
          '• 15 days (max 20 days if third-party processors are involved): Withdraw consent, restrict, or object to processing.\n'
          '• 20 days (max 30 days if third-party processors are involved): Delete personal data.\n'
          '• Non-retroactivity: Withdrawing consent does not retroactively invalidate lawful processing carried out prior to withdrawal.',
        ),
      ),
      LegalSection(
        title: tr(
          '4. Tự rút lại đồng ý & Xóa dữ liệu ngay trong ứng dụng',
          '4. In-App Consent Withdrawal & Cloud Data Deletion',
        ),
        body: tr(
          'Bạn có thể sử dụng nút "Rút lại đồng ý & Xóa dữ liệu đám mây" trong Cài đặt hoặc Hồ sơ tài khoản để xóa trực tiếp toàn bộ bản ghi thuộc tài khoản của bạn trong cả hai bảng user_library và play_history trên Supabase, xóa trạng thái đồng ý cục bộ và đăng xuất khỏi phiên hiện tại. Để xóa vĩnh viễn tài khoản xác thực (auth), vui lòng gửi email tới $kPrivacySupportEmail.',
          'You can use "Withdraw Consent & Delete Cloud Data" in Settings or Profile to delete your records from both user_library and play_history on Supabase, clear local consent state, and sign out. To permanently delete your Supabase Auth account record, email $kPrivacySupportEmail.',
        ),
      ),
    ];

List<LegalSection> termsOfUseSections() => [
      LegalSection(
        title: tr(
          '1. Phạm vi dịch vụ Khang Music',
          '1. Scope of Khang Music Service',
        ),
        body: tr(
          'Khang Music là ứng dụng phát nhạc cá nhân miễn phí do $kDataControllerName phát triển. Người dùng chịu trách nhiệm tự bảo mật thông tin đăng nhập tài khoản Khang Cloud của mình và sử dụng ứng dụng cho mục đích nghe nhạc cá nhân hợp pháp.',
          'Khang Music is a free personal music player developed by $kDataControllerName. You are responsible for safeguarding your Khang Cloud credentials and using the app for lawful personal listening.',
        ),
      ),
      LegalSection(
        title: tr(
          '2. Đồng bộ đám mây & Nội dung bên thứ ba',
          '2. Cloud Sync & Third-Party Streams',
        ),
        body: tr(
          'Tính năng đồng bộ thư viện qua Supabase hoàn toàn tùy chọn và chỉ kích hoạt khi bạn chủ động đánh dấu đồng ý trước khi đăng ký hoặc đăng nhập lần đầu. Dữ liệu âm thanh, ảnh bìa và lời bài hát được truy xuất trực tiếp từ các nguồn công khai hoặc dịch vụ trung gian tương thích theo yêu cầu phát của người dùng; Khang Music không lưu trữ bản sao âm thanh có bản quyền trên máy chủ riêng.',
          'Cloud sync via Supabase is optional and activated only after your active opt-in consent prior to sign-up or first-time sign-in. Audio streams, artwork, and lyrics are fetched on demand from public sources; Khang Music does not host copyrighted audio files on its own servers.',
        ),
      ),
      LegalSection(
        title: tr(
          '3. Bảo vệ dữ liệu cá nhân & Chấm dứt sử dụng',
          '3. Personal Data Protection & Termination',
        ),
        body: tr(
          'Mọi dữ liệu tài khoản được bảo vệ theo Luật Bảo vệ dữ liệu cá nhân số 91/2025/QH15 và Nghị định số 356/2025/NĐ-CP. Bạn có thể rút lại sự đồng ý và xóa dữ liệu đám mây (user_library và play_history) bất kỳ lúc nào ngay trong phần Cài đặt hoặc liên hệ $kPrivacySupportEmail để được hỗ trợ theo đúng thời hạn luật định.',
          'Account data is protected under Law No. 91/2025/QH15 and Decree No. 356/2025/NĐ-CP. You may withdraw consent and delete your cloud data (user_library and play_history) anytime in Settings or contact $kPrivacySupportEmail for assistance within statutory timelines.',
        ),
      ),
    ];
