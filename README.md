# claude-code-kit

Bộ skill, hook và quy ước CLAUDE.md tự build cho [Claude Code](https://code.claude.com), kèm installer cho level **user** hoặc **dự án** trên macOS, Linux và Windows.

## Có gì

| Thành phần | Mô tả |
|---|---|
| `skills/dual-brainstorm` | Trong `superpowers:brainstorming`, Claude và agy (Gemini Carbon/Neon/Argon/Hydrogen high) mỗi bên viết một bản thiết kế độc lập, rồi Claude tổng hợp có kiểm chứng. agy lỗi thì làm tiếp chỉ với Claude. |
| `skills/fe-via-agy` | Task FE tạo/chỉnh giao diện: agy code trước theo 3 mức `standard`/`advanced`/`complex` (model, effort, timeout chỉnh trong `skills/fe-via-agy/models.conf`), Claude review + fix; Claude tự code chỉ khi `AGY_ALL_FAILED`. Bug logic FE thì Claude tự sửa. |
| `hooks/require-agy.sh` | PreToolUse hook (Edit/Write/MultiEdit): chặn sửa file `.tsx .jsx .vue .svelte .css .scss .html` khi chưa có marker `.claude/.agy-ran-*` / `.claude/.fe-bugfix-*`. |
| `hooks/langfuse_otel.py` | (tuỳ chọn, `--langfuse`) Gửi trace lên Langfuse qua OTLP: hook Stop của Claude Code (mỗi lượt 1 trace, kèm generation và tool), và mỗi lần skill gọi agy. |
| `claude-md/rules.md` | Quy ước đi kèm (khi nào gọi dual-brainstorm, fe-via-agy, nhãn `[FE → fe-via-agy]` trong plan…). Installer chèn vào `CLAUDE.md` khi dùng `--claude-md`. |

## Yêu cầu

| | macOS | Ubuntu/Debian | Windows |
|---|---|---|---|
| Shell | `brew install bash` (bash ≥ 4, `/bin/bash` 3.2 không đủ) | có sẵn | [Git for Windows](https://git-scm.com/download/win) (Git Bash) — Claude Code trên Windows cũng cần nó |
| jq | `brew install jq` | `sudo apt install jq` | `winget install jqlang.jq` |
| timeout, sha1sum | `brew install coreutils` (script tự dùng `gtimeout`/`shasum`) | có sẵn | có sẵn trong Git Bash |
| agy (Antigravity CLI) | cài + đăng nhập | cài + đăng nhập | cài + đăng nhập |

Không có agy thì skill vẫn chạy được: dual-brainstorm chuyển sang chế độ chỉ Claude, fe-via-agy trả `AGY_ALL_FAILED` và Claude tự code.

## Cài đặt

```bash
git clone git@github.com:toannk38/claude-code-kit.git ~/claude-code-kit
cd ~/claude-code-kit
```

### Level user (áp dụng cho mọi dự án)

```bash
./install.sh                 # macOS / Linux / Git Bash — symlink vào ~/.claude
./install.sh --claude-md     # kèm quy ước vào ~/.claude/CLAUDE.md
```

```powershell
.\install.ps1                # Windows PowerShell (chép file, gọi install.sh qua Git Bash)
.\install.ps1 -ClaudeMd
```

### Level dự án (commit cùng repo, cả team dùng)

```bash
./install.sh --scope project --project ~/code/my-app --claude-md
```

```powershell
.\install.ps1 -Scope project -Project C:\code\my-app -ClaudeMd
```

Kết quả trong dự án: `.claude/skills/…`, `.claude/hooks/require-agy.sh`, hook đăng ký trong `.claude/settings.json` (dạng `bash "$CLAUDE_PROJECT_DIR/.claude/hooks/require-agy.sh"`), các dòng log/marker của agy thêm vào `.gitignore`, khối quy ước trong `CLAUDE.md`.

### Tuỳ chọn

| `install.sh` | `install.ps1` | Ý nghĩa |
|---|---|---|
| `--scope user\|project` | `-Scope` | Nơi cài (mặc định `user`) |
| `--project DIR` | `-Project` | Thư mục dự án (mặc định thư mục hiện tại) |
| `--mode link\|copy` | (luôn copy) | `link`: symlink về repo này, `git pull` là cập nhật. `copy`: chép file. Mặc định link cho user, copy cho project |
| `--skills a,b` | `-Skills a,b` | Chỉ cài một số skill |
| `--no-hook` | `-NoHook` | Không cài hook |
| `--claude-md` | `-ClaudeMd` | Chèn/cập nhật khối quy ước vào `CLAUDE.md` (giữa marker `<!-- claude-code-kit:begin/end -->`) |
| `--uninstall` | `-Uninstall` | Gỡ những gì kit đã cài |
| `--dry-run` | `-DryRun` | Chỉ in các việc sẽ làm |

Installer chạy lại bao nhiêu lần cũng được. Thứ đang có bị thay (skill cũ, `settings.json`, `CLAUDE.md`) được sao lưu vào `<.claude>/backups/claude-code-kit/<thời-điểm>/` (ngoài `skills/` để Claude không nạp nhầm bản cũ). Hook cũ trỏ tới `require-agy.sh` ở đường dẫn khác được thay, không nhân đôi. Nếu `CLAUDE.md` đã có quy ước viết tay (ngoài marker), installer bỏ qua để không chèn trùng.

## Langfuse (tuỳ chọn)

Trace Claude Code và agy lên Langfuse (cloud hoặc tự host, cần Langfuse server có endpoint OTLP `/api/public/otel/v1/traces`, tức v3 trở lên). Cần [uv](https://docs.astral.sh/uv/).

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
- agy: `agy-run.sh` và `run_agy.sh` đọc cùng các biến đó (Claude Code truyền `env` xuống lệnh Bash), mỗi lần gọi agy thành một trace `agy - <skill>`.
- Không có TTY (CI, script): dùng `--langfuse-host`, `--langfuse-public-key` và biến môi trường `LANGFUSE_SECRET_KEY`.
- Langfuse v4 chế độ `events_only` chỉ nhận trace qua OTLP (kit đã dùng OTLP). API đọc cũ `/api/public/traces` trả 404; xem dữ liệu qua giao diện web hoặc `/api/public/v2/observations`.
- Host sau Cloudflare: kit luôn gửi `User-Agent: claude-code-kit/1.0`, vì Browser Integrity Check chặn UA mặc định `Python-urllib` (403).
- Installer kiểm tra host + key (`GET /api/public/projects`) sau khi lưu. Lỗi khi gửi trace chỉ ghi vào `~/.claude/state/claude-code-kit-langfuse.log`, không bao giờ chặn Claude Code. `LANGFUSE_DEBUG=true` để log chi tiết, `LANGFUSE_MAX_CHARS` (mặc định 20000) giới hạn độ dài input/output.

## Cập nhật

- Cài kiểu `link`: `cd ~/claude-code-kit && git pull` là xong.
- Cài kiểu `copy` (dự án, Windows): `git pull` rồi chạy lại lệnh cài.

Mở lại phiên Claude Code sau khi cài/cập nhật hook.

## Đổi model cho fe-via-agy

Sửa `skills/fe-via-agy/models.conf` (mỗi mức một dòng: timeout, rồi các cặp `model:effort` thử lần lượt), kiểm tra rồi push:

```bash
bash skills/fe-via-agy/scripts/agy-run.sh --check   # đối chiếu slug với `agy models`
git commit -am "fe-via-agy: đổi model" && git push
```

## Thêm skill mới

1. Tạo `skills/<tên>/SKILL.md` (frontmatter `name`, `description`) và `scripts/`, `tests/` nếu cần.
2. Trong `SKILL.md`, gọi script bằng `"<skill-dir>/scripts/…"` (Claude Code cho biết "Base directory for this skill" khi nạp skill) thay vì đường dẫn cứng `~/.claude/...`, để skill chạy được ở cả level user và dự án.
3. Thêm test `skills/<tên>/tests/test-*.sh`, chạy `bash tests/run-all.sh`.
4. Commit + push; installer tự nhận mọi thư mục có `SKILL.md` trong `skills/`.

## Test

```bash
bash tests/run-all.sh
```

`tests/test-install.sh` chạy installer trong một HOME giả, không đụng `~/.claude` thật.
