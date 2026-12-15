---
name: fe-via-agy
description: Use for every frontend task that BUILDS or CHANGES UI — a new feature/page/component/view/form, or changing layout, styling (CSS/SCSS/Tailwind), markup, visual design, responsive behaviour — in React, Vue, Svelte, Next/Nuxt or plain HTML/CSS/JS/TS, before writing that code. agy (Antigravity CLI: Gemini Neon Medium, then Hydrogen High) writes the code first; Claude reviews, verifies and fixes; Claude codes it itself only after AGY_ALL_FAILED. NOT for logic bug fixes in frontend code (wrong state, event handling, data flow, validation, API calls, crashes) — Claude fixes those directly (use .fe-bugfix marker for the hook). Applies inside Superpowers executing-plans and subagent-driven-development (tasks labelled [FE → fe-via-agy]). Not for brainstorming or writing-plans.
---

# fe-via-agy: agy code trước, Claude review + fix

agy không thấy hội thoại này. Nó chỉ thấy file spec bạn viết và repo.

## Phạm vi: task nào đi qua agy
| Đi qua agy (skill này) | Claude tự sửa (KHÔNG dùng agy) |
|---|---|
| Tính năng mới có giao diện: page, component, view, form, modal… | Bug logic: state sai, event handler, data flow, validation, gọi API, xử lý lỗi, crash, race condition |
| Chỉnh giao diện: layout, style, markup, responsive, thiết kế lại component | Bug type/build/lint, refactor không đổi giao diện |
| Bug giao diện cần chỉnh layout/style/markup đáng kể | Sửa logic mà chỉ kèm chỉnh markup rất nhỏ (thêm 1 attribute, đổi 1 prop) |

Không chắc thì hỏi: "Sau khi xong, giao diện có trông khác hoặc có màn hình/thành phần mới không?" Có → agy. Không → Claude.

**Bug logic (Claude tự sửa):** theo superpowers:systematic-debugging / TDD như bình thường. Trước khi sửa file FE, tạo marker cho hook rồi xoá khi xong:
```bash
mkdir -p .claude && touch .claude/.fe-bugfix-<id>    # id ngắn, vd bug-cart-total
# ... sửa, verify ...
rm -f .claude/.fe-bugfix-<id>
```
Không dùng marker này để né agy cho tính năng mới hay chỉnh giao diện.

## Quy tắc cứng (với task trong phạm vi agy)
- KHÔNG tự viết code FE (trừ file test) trước khi chạy `agy-run.sh` cho task đó.
- Chỉ tự code FE khi nhận `AGY_ALL_FAILED`.
- Hook `require-agy.sh` (`~/.claude/hooks/` hoặc `.claude/hooks/` của dự án) chặn Edit/Write file `.tsx .jsx .vue .svelte .css .scss .html` trong git repo nếu chưa có marker `.claude/.agy-ran-*` hoặc `.claude/.fe-bugfix-*` (mới hơn 60 phút). Với task trong phạm vi agy, bị chặn nghĩa là bạn đang đi tắt: quay lại bước 1. Không tự `touch` marker `.agy-ran-*` để lách hook. Ngoại lệ duy nhất: review/fix của task agy ĐÃ chạy kéo dài quá 60 phút thì được `touch .claude/.agy-ran-<task-id>` của chính task đó.
- `.js/.ts` thuần UI không bị hook kiểm tra nhưng vẫn theo skill này.

## Các bước

Chạy mọi lệnh từ thư mục gốc của repo/worktree đang làm (Superpowers worktree cũng vậy).

### 1. Base
```bash
BASE=$(git rev-parse HEAD); git status --porcelain
```
Ghi lại cả hai. KHÔNG commit WIP. Chọn `TASK_ID` ngắn, duy nhất (vd `task3-login-form`; trong plan dùng số task).

### 2. TDD (khi đang theo superpowers:test-driven-development)
- Claude tự viết test và chạy thấy FAIL (RED) như bình thường. Hook cho phép file test.
- agy chỉ viết implementation để test pass. Đường dẫn test + lệnh chạy test đưa vào spec làm acceptance criteria.

### 3. Spec: `.claude/agy-task-<TASK_ID>.md`
Phải tự đủ ngữ cảnh. Trước khi viết, đọc `package.json` (scripts, framework, version), 1–2 component có sẵn cùng loại, design tokens/theme, cấu trúc thư mục. Gồm:
1. **Mục tiêu**: trích nguyên văn task trong plan/brief nếu có, kèm interface (props, tên export, kiểu) mà task khác dùng.
2. **File/thư mục được phép sửa/tạo**: bắt buộc có heading `## File được phép sửa/tạo`, mỗi dòng `` - `đường/dẫn` `` (tương đối với repo, token `...` đầu tiên của dòng là đường dẫn; thư mục ghi kèm `/`; glob sẽ bị thu về thư mục cha). Script đọc mục này để cấp quyền `write_file` cho agy **chỉ đúng các đường dẫn đó**: thiếu mục thì script dừng với `AGY_SPEC_ERROR`; file không liệt kê thì agy không ghi được (và bị từ chối là dừng cả lượt).
3. **Stack + convention**: framework/version, styling (Tailwind/CSS modules/…), component/hook có sẵn nên tái dùng (kèm đường dẫn), design tokens, quy ước đặt tên, i18n nếu có.
4. **Ràng buộc**: không sửa backend/API, không sửa file test, không thêm dependency trừ khi spec cho phép, không commit; xử lý loading/error/empty state; a11y cơ bản (label, alt, role, focus, keyboard).
5. **Acceptance criteria + lệnh test cần pass** (đường dẫn file test, lệnh lint/typecheck/test). Viết lệnh chạy được từ thư mục gốc repo, không `cd ... &&` (vd `node --test dashboard/static/tests/`), và lệnh phải có trong `permissions.allow` của agy, nếu không agy bị chặn và dừng.

### 4. Chạy agy
```bash
bash "<skill-dir>/scripts/agy-run.sh" .claude/agy-task-<TASK_ID>.md <TASK_ID>
```
- `<skill-dir>` là "Base directory for this skill" mà Claude Code hiển thị khi nạp skill (level user: `~/.claude/skills/fe-via-agy`; level dự án: `.claude/skills/fe-via-agy`).
- Gọi Bash với `timeout: 2400000`. Nếu công cụ vẫn giới hạn thấp hơn, chạy `run_in_background: true` và chờ thông báo hoàn tất, không poll.
- Script thử lần lượt `gemini-4-neon-medium` → `gemini-4-hydrogen-high` (ghi đè bằng `AGY_MODELS`), timeout mỗi model `AGY_TIMEOUT` (900s). Log: `.claude/agy-logs/`.
- Model sau chạy trên working tree mà model trước có thể đã sửa dở (script không revert). Khi review, xem cả hai log.
- Exit 2 (không phải git repo): skill không áp dụng được, làm theo kịch bản gốc và nói rõ với user.

### 5. `AGY_OK` → review + fix
1. `git diff $BASE` và `git status --porcelain` (gồm file mới). Tìm: sửa ngoài phạm vi, import/API/component/prop bịa, xoá nhầm code, hardcode (màu, chuỗi, URL thay vì token/i18n/config), sửa file test, dependency mới, `console.log`/code thừa. Có `AGY_WARN` thì agy đã bị chặn một lệnh shell: kiểm tra phần dang dở. Khi output có `AGY_DENIED` + `AGY_ALLOW_CMD` (cả lúc OK lẫn `AGY_ALL_FAILED`): **không tự chạy** dòng lệnh thêm quyền (nó sửa cấu hình chung của user); gửi nguyên văn cho user kèm danh sách lệnh bị chặn và cảnh báo ⚠ nếu có. Log (`.claude/agy-logs/*.log`) giờ liệt kê từng công cụ agy gọi (`[run_command ERROR] <lệnh>` = bị chặn); file `.jsonl` cùng tên là output gốc.
2. Chạy lint, typecheck, test, build có trong dự án (đọc `package.json` scripts). Đọc output thật.
3. Kiểm UI: loading/error/empty state, responsive, a11y cơ bản. Có Playwright/e2e thì chạy.
4. Tự sửa đến khi sạch. Code agy sửa ngoài phạm vi thì revert đúng phần đó (`git checkout $BASE -- <file>` chỉ với file vốn sạch ở base, hoặc sửa tay). Không sửa test cho khớp code; test sai thì báo user.

### 6. `AGY_ALL_FAILED`
- Báo user 1 dòng: model nào lỗi, lý do, đường dẫn log (lấy từ output script).
- Claude tự implement theo kịch bản gốc (TDD/Superpowers), verify đầy đủ như bước 5.2–5.3. Marker đã được tạo nên hook cho phép.

### 7. Kết thúc task
```bash
rm -f .claude/.agy-ran-<TASK_ID> .claude/agy-task-<TASK_ID>.md
```
- fe-via-agy không tự commit. Commit theo bước commit của plan/workflow đang chạy (Superpowers), chỉ `git add` file của task, không bao giờ add `.claude/agy-*`. Kiểm tra `git status` trước khi commit.
- Log trong `.claude/agy-logs/` giữ lại (installer đã thêm vào gitignore global hoặc `.gitignore` của dự án).

### 8. Báo cáo (trong report task/ tin nhắn cuối)
- Ai code: `agy <slug>` (lấy từ `AGY_OK model=`) hay `Claude (AGY_ALL_FAILED: <lý do>)`.
- Danh sách bug/vấn đề Claude đã sửa trong code agy (mỗi dòng một mục, file:dòng).
- Kết quả lint / typecheck / test / build (lệnh + kết quả). Superpowers implementer: ghi vào report file, kèm TDD evidence như template yêu cầu.

## Khi chạy trong Superpowers
- Task FE chạy TUẦN TỰ, không song song: mọi agy dùng chung working tree. Không dispatch hai implementer FE cùng lúc.
- subagent-driven-development: implementer subagent của task FE chạy skill này (controller ghi trong dispatch prompt). Implementer vẫn commit theo plan và viết report như template. Task reviewer và final review của Superpowers giữ nguyên.
- executing-plans: Claude là implementer. Bước "Implement" của task FE = bước 3–5 của skill này. `task-start`/`task-done`, ledger, commit giữ nguyên.
- Review ở skill này chỉ nhằm code chạy đúng và pass verify. Review tổng thể (spec compliance, chất lượng, whole-branch) do task reviewer / code-reviewer / verification-before-completion của Superpowers làm, không làm trùng.
- Task bug logic trong plan (không có nhãn `[FE → fe-via-agy]`) hoặc trong systematic-debugging: Claude/implementer tự sửa, dùng marker `.fe-bugfix-*`.
- brainstorming và writing-plans KHÔNG gọi agy (mockup trong `.superpowers/brainstorm/` được hook bỏ qua). Chỉ gọi ở bước implement.

## Sai lầm thường gặp
| Ý nghĩ | Thực tế |
|---|---|
| "Sửa CSS 1 dòng, gọi agy làm gì" | Vẫn là chỉnh giao diện. Chạy agy; nhỏ thì nó xong nhanh. |
| "Bug trong component, gọi agy sửa" | Bug logic → Claude tự sửa (marker `.fe-bugfix-*`). agy chỉ cho tính năng mới / chỉnh giao diện. |
| "Tính năng mới nhưng gọi là fix cho nhanh" | Có giao diện mới hoặc giao diện trông khác → agy. |
| "agy viết dở, mình viết lại cho nhanh" | Chỉ tự code khi AGY_ALL_FAILED. AGY_OK thì review + fix code của agy. |
| "Spec ngắn thôi, agy tự hiểu" | agy không thấy hội thoại. Thiếu file/convention/test thì nó đoán, và đoán sai. |
| "Test fail vì test sai, sửa test cho xong" | Test là acceptance criteria. Báo user. |
| "Chạy hai task FE song song cho nhanh" | Hai agy cùng ghi một working tree. Tuần tự. |
