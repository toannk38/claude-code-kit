# claude-code-kit

[English](README.md) | **Tiếng Việt**

Bộ skill, hook và quy ước `CLAUDE.md` tự build cho [Claude Code](https://code.claude.com), kèm installer cho level **user** hoặc **dự án** trên macOS, Linux và Windows.

Kit này dùng đi kèm [Superpowers](https://github.com/obra/superpowers): Superpowers điều phối quy trình (brainstorm → plan → implement → review), còn kit đưa thêm agent thứ hai là agy (Antigravity CLI, model Gemini) vào hai điểm của quy trình đó, và thêm một lượt trau chuốt câu chữ cho tài liệu Claude viết. Nên dùng thêm [Langfuse](https://langfuse.com) để trace, nhờ vậy thấy được từng agent thực sự đã làm gì.

> Dự án cá nhân, không chính thức. Không liên kết với hay được bảo trợ bởi Anthropic, Google, Superpowers hoặc Langfuse.

## Các phần phối hợp ra sao

| Bước của Superpowers | Kit thêm gì | Ai làm gì |
|---|---|---|
| `brainstorming` | `dual-brainstorm` | Claude và agy mỗi bên viết một bản thiết kế độc lập; Claude kiểm chứng, tổng hợp rồi hỏi bạn chốt |
| `writing-plans` | quy ước trong `CLAUDE.md` | Claude gắn nhãn `[FE → fe-via-agy]` cho task giao diện |
| `subagent-driven-development` / `executing-plans` | `fe-via-agy` + `require-agy.sh` | agy code task giao diện trước; Claude review, verify và fix |
| bất kỳ bước nào tạo ra tài liệu cho người đọc | `docs-via-agy` | Claude viết; agy sửa văn phong; Claude kiểm tra nội dung và ý nghĩa không bị đổi |
| `systematic-debugging`, `test-driven-development`, các bước review | không thêm gì, dùng nguyên bản | Claude |

## Có gì

| Thành phần | Mô tả |
|---|---|
| `skills/dual-brainstorm` | Trong `superpowers:brainstorming`, Claude và agy (Gemini Carbon/Neon/Argon/Hydrogen high) mỗi bên viết một bản thiết kế độc lập, rồi Claude tổng hợp có kiểm chứng. agy lỗi thì làm tiếp chỉ với Claude. |
| `skills/fe-via-agy` | Task FE tạo/chỉnh giao diện: agy code trước theo 3 mức `standard`/`advanced`/`complex` (model, effort, timeout chỉnh trong `skills/fe-via-agy/models.conf`), Claude review + fix; Claude tự code chỉ khi `AGY_ALL_FAILED`. Bug logic FE thì Claude tự sửa. |
| `skills/docs-via-agy` | Sau khi Claude viết README, hướng dẫn, báo cáo hay đề xuất, agy (Gemini Neon medium, dự phòng Helium medium, chỉnh trong `skills/docs-via-agy/models.conf`) trả về một bản đã sửa văn phong. Script báo các chỗ code, link, số liệu, heading bị đổi; Claude kiểm tra ý nghĩa rồi mới cập nhật file. Không dùng cho spec, plan hay file hướng dẫn cho agent. Nội dung được gửi sang Gemini nên file có secret sẽ được bỏ qua. |
| `hooks/require-agy.sh` | PreToolUse hook (Edit/Write/MultiEdit): chặn sửa file `.tsx .jsx .vue .svelte .css .scss .html` khi chưa có marker `.claude/.agy-ran-*` / `.claude/.fe-bugfix-*`. |
| `hooks/langfuse_otel.py` | (nên dùng, `--langfuse`) Gửi trace lên Langfuse qua OTLP: hook Stop của Claude Code (mỗi lượt 1 trace, kèm generation và tool), và mỗi lần skill gọi agy. |
| `claude-md/rules.md` | Quy ước đi kèm (khi nào gọi dual-brainstorm, fe-via-agy, docs-via-agy, nhãn `[FE → fe-via-agy]` trong plan…). Installer chèn vào `CLAUDE.md` khi dùng `--claude-md`. |

Nội dung skill, quy ước và thông báo của script viết bằng tiếng Anh; Claude vẫn trả lời bạn bằng ngôn ngữ bạn dùng.

## Yêu cầu

| | macOS | Ubuntu/Debian | Windows |
|---|---|---|---|
| Shell | `brew install bash` (bash ≥ 4, `/bin/bash` 3.2 không đủ) | có sẵn | [Git for Windows](https://git-scm.com/download/win) (Git Bash) — Claude Code trên Windows cũng cần nó |
| jq | `brew install jq` | `sudo apt install jq` | `winget install jqlang.jq` |
| timeout, sha1sum | `brew install coreutils` (script tự dùng `gtimeout`/`shasum`) | có sẵn | có sẵn trong Git Bash |
| Superpowers | plugin Claude Code, xem bên dưới | như bên | như bên |
| agy (Antigravity CLI) | cài + đăng nhập | cài + đăng nhập | cài + đăng nhập |
| uv (chỉ cần cho Langfuse) | [cài uv](https://docs.astral.sh/uv/) | như bên | `winget install astral-sh.uv` |

Không có agy thì skill vẫn chạy được: dual-brainstorm chuyển sang chế độ chỉ Claude, fe-via-agy trả `AGY_ALL_FAILED` và Claude tự code, docs-via-agy giữ nguyên bản của Claude.

## Cài đặt

### 1. Superpowers

Trong Claude Code:

```
/plugin install superpowers@claude-plugins-official
```

Các cách cài khác xem ở [README của Superpowers](https://github.com/obra/superpowers#installation).

### 2. Kit

```bash
git clone https://github.com/toannk38/claude-code-kit.git ~/claude-code-kit
cd ~/claude-code-kit
```

#### Level user (áp dụng cho mọi dự án)

```bash
./install.sh --claude-md     # macOS / Linux / Git Bash — symlink vào ~/.claude + quy ước vào ~/.claude/CLAUDE.md
./install.sh                 # chỉ skill + hook, không kèm quy ước
```

```powershell
.\install.ps1 -ClaudeMd      # Windows PowerShell (chép file, gọi install.sh qua Git Bash)
.\install.ps1
```

Dùng cùng Superpowers thì nên có `--claude-md`: chính các quy ước này bảo Claude gọi skill của kit đúng bước trong quy trình Superpowers.

#### Level dự án (commit cùng repo, cả team dùng)

```bash
./install.sh --scope project --project ~/code/my-app --claude-md
```

```powershell
.\install.ps1 -Scope project -Project C:\code\my-app -ClaudeMd
```

Kết quả trong dự án: `.claude/skills/…`, `.claude/hooks/require-agy.sh`, hook đăng ký trong `.claude/settings.json` (dạng `bash "$CLAUDE_PROJECT_DIR/.claude/hooks/require-agy.sh"`), các dòng log/marker của agy thêm vào `.gitignore`, khối quy ước trong `CLAUDE.md`.

### 3. Langfuse (nên dùng)

```bash
./install.sh --langfuse
```

Xem [Trace các agent bằng Langfuse](#trace-các-agent-bằng-langfuse).

### Tuỳ chọn

| `install.sh` | `install.ps1` | Ý nghĩa |
|---|---|---|
| `--scope user\|project` | `-Scope` | Nơi cài (mặc định `user`) |
| `--project DIR` | `-Project` | Thư mục dự án (mặc định thư mục hiện tại) |
| `--mode link\|copy` | (luôn copy) | `link`: symlink về repo này, `git pull` là cập nhật. `copy`: chép file. Mặc định link cho user, copy cho project |
| `--skills a,b` | `-Skills a,b` | Chỉ cài một số skill |
| `--no-hook` | `-NoHook` | Không cài hook |
| `--claude-md` | `-ClaudeMd` | Chèn/cập nhật khối quy ước vào `CLAUDE.md` (giữa marker `<!-- claude-code-kit:begin/end -->`) |
| `--langfuse` | (chạy `install.sh` trong Git Bash) | Cấu hình Langfuse, xem bên dưới |
| `--uninstall` | `-Uninstall` | Gỡ những gì kit đã cài |
| `--dry-run` | `-DryRun` | Chỉ in các việc sẽ làm |

Installer chạy lại bao nhiêu lần cũng được. Thứ đang có bị thay (skill cũ, `settings.json`, `CLAUDE.md`) được sao lưu vào `<.claude>/backups/claude-code-kit/<thời-điểm>/` (ngoài `skills/` để Claude không nạp nhầm bản cũ). Hook cũ trỏ tới `require-agy.sh` ở đường dẫn khác được thay, không nhân đôi. Nếu `CLAUDE.md` đã có quy ước viết tay (ngoài marker), installer bỏ qua để không chèn trùng.

## Trace các agent bằng Langfuse

Khi có nhiều agent cùng tham gia (Claude, agy với nhiều model Gemini và model dự phòng), chỉ nhìn khung chat thì không thấy được ai đã làm gì. Trace không bắt buộc nhưng nên dùng, để trả lời các câu hỏi như:

- Task này agy chạy model nào, mức nào, mất bao lâu, có lỗi rồi chuyển sang model dự phòng không.
- Chính xác đã gửi gì cho agy (toàn bộ spec/brief) và nó trả lời gì.
- Trong một lượt Claude đã gọi những tool nào, input/output ra sao, mỗi generation tốn bao nhiêu token.

| Trace | Mỗi trace là | Nội dung |
|---|---|---|
| `Claude Code - Turn N` | prompt của bạn → câu trả lời cuối của Claude | các generation (model, token), tool call kèm input/output; session = phiên Claude Code |
| `agy - fe-via-agy` | một lần thử một model cho task giao diện | spec, log, model, trạng thái và lý do lỗi; metadata `task`, `level`; session `fe-via-agy-<task>` |
| `agy - dual-brainstorm` | một lần agy viết thiết kế | brief, bản thiết kế, model, trạng thái; session `dual-brainstorm-<topic>` |
| `agy - docs-via-agy` | một lần thử một model cho tài liệu | prompt kèm tài liệu, bản đã sửa, model, trạng thái; session `docs-via-agy-<file>` |

Lọc theo tag `claude-code`, `agy`, `fe-via-agy`, `dual-brainstorm`, `docs-via-agy`. Giới hạn hiện tại: các bước bên trong subagent của Claude không được trace (chỉ thấy tool call khởi chạy subagent), và trace của agy không có số token.

> **Quyền riêng tư:** trace chứa prompt của bạn, câu trả lời của Claude và input/output của tool, có thể gồm mã nguồn, nội dung file và cả secret mà lệnh in ra. Chỉ gửi tới Langfuse mà bạn tin tưởng (cần thì tự host), và tắt trace cho dự án nhạy cảm bằng `--langfuse-off`.

### Cấu hình

Dùng được với Langfuse cloud hoặc tự host; server cần có endpoint OTLP `/api/public/otel/v1/traces`, tức v3 trở lên. Cần [uv](https://docs.astral.sh/uv/).

```bash
# 1. Key mặc định cho mọi dự án (level user): hỏi host, public key, secret key (nhập ẩn)
./install.sh --langfuse
./install.sh --langfuse --langfuse-host https://langfuse.example.com

# 2. Dự án cần cặp key riêng (ghi đè mặc định): hỏi có dùng key riêng không
./install.sh --scope project --project ~/code/app --langfuse
./install.sh --scope project --project ~/code/app --langfuse-inherit   # quay về key mặc định
./install.sh --scope project --project ~/code/app --langfuse-off       # tắt cho dự án này
```

- Level user: ghi `TRACE_TO_LANGFUSE`, `LANGFUSE_BASE_URL`, `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` vào khối `env` của `~/.claude/settings.json` (chmod 600), và thêm một hook `Stop` duy nhất chạy `uv run … langfuse_otel.py stop-hook`.
- Level dự án: key riêng nằm trong `<dự án>/.claude/settings.local.json` (được thêm vào `.gitignore`, không commit). Claude Code ưu tiên file này hơn settings level user nên dự án dùng key riêng, dự án khác vẫn dùng key mặc định.
- agy: `agy-run.sh`, `run_agy.sh` và `agy-polish.sh` đọc cùng các biến đó (Claude Code truyền `env` xuống lệnh Bash), mỗi lần gọi agy thành một trace `agy - <skill>`.
- Không có TTY (CI, script): dùng `--langfuse-host`, `--langfuse-public-key` và biến môi trường `LANGFUSE_SECRET_KEY`.
- Langfuse v4 chế độ `events_only` chỉ nhận trace qua OTLP (kit đã dùng OTLP). API đọc cũ `/api/public/traces` trả 404; xem dữ liệu qua giao diện web hoặc `/api/public/v2/observations`.
- Host sau Cloudflare: kit luôn gửi `User-Agent: claude-code-kit/1.0`, vì Browser Integrity Check chặn UA mặc định `Python-urllib` (403).
- Installer kiểm tra host + key (`GET /api/public/projects`) sau khi lưu. Lỗi khi gửi trace chỉ ghi vào `~/.claude/state/claude-code-kit-langfuse.log`, không bao giờ chặn Claude Code. `LANGFUSE_DEBUG=true` để log chi tiết, `LANGFUSE_MAX_CHARS` (mặc định 20000) giới hạn độ dài input/output.

## Cập nhật

- Cài kiểu `link`: `cd ~/claude-code-kit && git pull` là xong.
- Cài kiểu `copy` (dự án, Windows): `git pull` rồi chạy lại lệnh cài.

Mở lại phiên Claude Code sau khi cài/cập nhật hook.

## Đổi model của agy

Sửa `skills/fe-via-agy/models.conf` (mỗi mức một dòng) hoặc `skills/docs-via-agy/models.conf` (một dòng `polish`): timeout, rồi các cặp `model:effort` thử lần lượt. Kiểm tra rồi commit:

```bash
bash skills/fe-via-agy/scripts/agy-run.sh --check      # đối chiếu slug với `agy models`
bash skills/docs-via-agy/scripts/agy-polish.sh --check
git commit -am "Change agy models"
```

## Thêm skill mới

1. Tạo `skills/<tên>/SKILL.md` (frontmatter `name`, `description`) và `scripts/`, `tests/` nếu cần.
2. Trong `SKILL.md`, gọi script bằng `"<skill-dir>/scripts/…"` (Claude Code cho biết "Base directory for this skill" khi nạp skill) thay vì đường dẫn cứng `~/.claude/...`, để skill chạy được ở cả level user và dự án.
3. Thêm test `skills/<tên>/tests/test-*.sh`, chạy `bash tests/run-all.sh`.
4. Commit; installer tự nhận mọi thư mục có `SKILL.md` trong `skills/`.

## Test

```bash
bash tests/run-all.sh
```

`tests/test-install.sh` chạy installer trong một HOME giả, không đụng `~/.claude` thật.
