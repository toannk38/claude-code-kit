---
name: dual-brainstorm
description: Trong brainstorm thiết kế (kèm superpowers:brainstorming), Claude và agy (Gemini Carbon/Neon/Argon/Hydrogen high) mỗi bên viết một bản thiết kế độc lập, rồi Claude tổng hợp và chốt phương án cuối. Nếu agy không chạy được thì làm tiếp chỉ với Claude.
---

# Brainstorm hai bản: Claude + agy

Mục đích: có hai bản thiết kế độc lập từ hai dòng model khác nhau cho cùng một yêu cầu, rồi tổng hợp có kiểm chứng, để khai phá hướng mới và bắt giả định sai/hallucination trước khi viết spec.

## Khi nào chạy
- Trong `superpowers:brainstorming`, sau khi Playback đã được user xác nhận và việc được xếp loại "project", trước bước Written design.
- Hoặc khi user gọi trực tiếp skill này (`/dual-brainstorm`).
- Bỏ qua với quick task / small change, trừ khi user yêu cầu.

## Thư mục làm việc
`docs/superpowers/specs/drafts/YYYY-MM-DD-<topic>/`, gán vào biến `DIR`, gồm:
- `brief.md`: yêu cầu (không có giải pháp)
- `brief_agy_prompt.md`: brief + chỉ dẫn cho agy
- `design-claude.md`: bản A
- `design-agy.md`: bản B (nếu agy chạy được)
- `synthesis.md`: bảng tổng hợp
Thư mục drafts không cần commit trừ khi user muốn.

## Bước 1: Viết brief (chỉ yêu cầu)
Từ các vòng Playback đã xác nhận, viết `brief.md` tự đủ ngữ cảnh (agy không thấy phiên này):
- Mục đích, goals, non-goals, trạng thái hiện tại, ràng buộc (stack, hạ tầng, quy mô, deadline), prior art.
- Đường dẫn file/thư mục liên quan trong repo.
- KHÔNG đưa phương án, công nghệ đã chọn, hay gợi ý thiết kế của Claude, trừ khi đó là ràng buộc user đã nêu.
- Khung mục bắt buộc cho cả hai bản: (1) Tóm tắt hướng tiếp cận, (2) Kiến trúc & thành phần, (3) Dữ liệu/schema, (4) API/giao diện, (5) Xử lý lỗi & edge case, (6) Test, (7) Rủi ro & giả định chưa kiểm chứng, (8) Phương án thay thế đã cân nhắc và vì sao loại.

## Bước 2: Claude viết bản A và LƯU TRƯỚC
Viết `design-claude.md` theo khung mục. Đánh dấu `[chưa kiểm chứng]` cho mọi khẳng định về API/thư viện/version chưa check. Lưu file xong mới sang bước 3. Không sửa bản A sau khi đã đọc bản B; mọi điều chỉnh đi vào synthesis.

## Bước 3: agy viết bản B

### Prompt
`brief_agy_prompt.md` = nội dung `brief.md` + đoạn cuối:
"Hãy tự thiết kế giải pháp theo đúng khung mục trên. Chỉ đọc file trong repo, không tạo/sửa file nào. Ưu tiên công cụ đọc có sẵn (read_file, list_dir, grep_search); chỉ chạy lệnh shell chỉ đọc (find, ls, grep, rg, cat, head, wc, git log/show/diff) khi thật cần, và nếu một lệnh bị từ chối thì bỏ qua và viết tiếp. Đánh dấu [phỏng đoán] với điều bạn không chắc. Trả về toàn bộ bản thiết kế dạng markdown."

### Model (chỉ dùng mức suy luận high)
Thứ tự ưu tiên, lấy model đầu tiên có trong `agy models`:
1. Gemini Carbon, high
2. Gemini Neon, high
3. Gemini Argon, high
4. Gemini Hydrogen, high
5. Không có model nào ở trên: coi như agy không dùng được, chuyển sang chế độ chỉ Claude (xem dưới).
- Chỉ nhận slug dạng `...-<họ>-high` (vd `gemini-4-carbon-high`). Họ nào chỉ có bản Orchestrator (vd `gemini-pro-orchestrator-argon`) hoặc không có bản high thì bỏ qua họ đó; không dùng xhigh.
- KHÔNG dùng model Claude trong agy (Opus/Sonnet), không hạ xuống low/medium.
- Nếu CLAUDE.md hoặc môi trường có sẵn `AGY_MODEL` thì script dùng luôn giá trị đó.

### Gọi agy
Chạy từ thư mục gốc repo. `<skill-dir>` là "Base directory for this skill" mà Claude Code hiển thị khi nạp skill (cài level user: `~/.claude/skills/dual-brainstorm`; level dự án: `.claude/skills/dual-brainstorm`). Script tự chọn model và tự thử hai cách gọi (stream-json, rồi giả lập TTY). Không bao giờ dùng `--dangerously-skip-permissions`.

```bash
bash "<skill-dir>/scripts/run_agy.sh" "$DIR/brief_agy_prompt.md" "$DIR/agy_raw"
```

Kết quả:
- Exit 0: stdout có `OK MODEL=<slug> METHOD=... OUT=<file>` (cách stream-json kèm `TEXT=<out>.md` là câu trả lời đã tách sẵn: chép vào `design-agy.md`). File `.txt` (cách TTY) là output dạng text đã làm sạch: chép phần bản thiết kế vào `design-agy.md`. Dòng `WARN AGY_DENIED`/`WARN f=...` = agy vẫn trả lời nhưng bị chặn một số lệnh: báo user và gửi nguyên văn lệnh thêm quyền.
- Exit 5 (`FAIL AGY_DENIED`): agy dừng vì bị chặn lệnh shell. Script in các lệnh bị chặn và một dòng lệnh thêm quyền (sau `AGY_ALLOW_CMD`). **Không tự chạy lệnh đó** (sửa cấu hình chung của user): gửi nguyên văn cho user kèm danh sách lệnh bị chặn và cảnh báo ⚠ nếu có; tiếp tục ở chế độ chỉ Claude. Nếu user thêm quyền ngay thì chạy lại script một lần.
- Exit 3 (không tìm thấy model): chạy `agy models` một lần, tự tìm slug high theo thứ tự Carbon → Neon → Argon → Hydrogen (bỏ qua bản Orchestrator). Nếu có, chạy lại script với `AGY_MODEL=<slug>`. Nếu không có, chuyển sang chế độ chỉ Claude.
- Exit khác 0 còn lại (agy chưa cài, chưa đăng nhập, hết quota, timeout, output rỗng): đọc `agy_raw.err` để biết lý do, rồi chuyển sang chế độ chỉ Claude. Không thử lại quá 1 lần.

### Chế độ chỉ Claude (khi agy không dùng được)
- Báo user một câu: agy không chạy được, lý do ngắn gọn (lấy từ lỗi), và brainstorm sẽ tiếp tục chỉ với Claude. Không dừng lại chờ user.
- Tuyệt đối không tự viết thay "bản của agy".
- Để bù lại góc nhìn thứ hai: Claude tự phản biện bản A theo khung mục, đóng vai người review khó tính. Với mỗi mục, nêu ít nhất một hướng thay thế nghiêm túc và một giả định có thể sai. Ghi vào `synthesis.md` ở dạng "Bản A + tự phản biện".
- Phần kiểm chứng ở Bước 4 vẫn làm đầy đủ.
- Dòng đầu `synthesis.md` ghi: `Chế độ: chỉ Claude (agy không dùng được: <lý do>)`.

## Bước 4: Tổng hợp có kiểm chứng
So từng mục của khung. Mỗi mục xếp vào một loại:
- **Trùng nhau**: giữ, nhưng vẫn kiểm chứng nếu có khẳng định kỹ thuật cụ thể (hai model đồng ý không phải là bằng chứng).
- **Chỉ một bên có**: đánh giá theo ràng buộc trong brief, nhận hoặc loại kèm lý do.
- **Mâu thuẫn về sự thật** (API có hàm X không, version hỗ trợ gì, giới hạn hệ thống): kiểm chứng bằng code trong repo, docs chính thức, hoặc chạy thử nhanh; ghi bằng chứng.
- **Mâu thuẫn về lựa chọn/trade-off** (đều hợp lệ): nêu gọn hai phương án, đề xuất một, để user quyết.

Không thiên vị bản A chỉ vì là bản của mình; nếu bản B tốt hơn ở mục nào thì nói rõ.

Ghi `synthesis.md`. Dòng đầu ghi chế độ và model agy đã dùng (nói rõ nếu không dùng được Carbon mà phải dùng model sau trong danh sách). Trình user dạng:

| Mục | Claude (A) | agy (B) | Chốt | Lý do / bằng chứng |
|---|---|---|---|---|

Kèm danh sách ngắn: "Ý tưởng mới đáng giá từ agy", "Giả định sai đã bắt được", "Cần user quyết". Hỏi user các điểm cần quyết, mỗi lần một câu, theo phong cách Superpowers.

## Bước 5: Quay lại luồng Superpowers
Sau khi user quyết xong: viết spec cuối vào `docs/superpowers/specs/YYYY-MM-DD-<topic>-design.md` (hoặc vị trí user đã chọn), thêm mục ngắn "Nguồn gốc quyết định" trỏ tới `synthesis.md`. Tiếp tục builder check, chờ user duyệt, rồi `superpowers:writing-plans` như bình thường.
