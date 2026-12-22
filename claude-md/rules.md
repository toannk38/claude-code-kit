## Brainstorm hai bản với agy
Khi dùng superpowers:brainstorming và việc được xếp loại "project",
trước bước Written design hãy gọi skill `dual-brainstorm`.
Nếu agy không chạy được thì tiếp tục chỉ với Claude theo hướng dẫn trong skill.
Spec cuối vẫn ghi vào docs/superpowers/specs/ như bình thường,
sau đó tiếp tục builder check và superpowers:writing-plans.

## Frontend
- Task FE **tạo tính năng mới có giao diện hoặc chỉnh giao diện** (layout, style, markup, responsive) đi qua skill `fe-via-agy`: Claude (model/effort hiện tại) lo yêu cầu, plan, spec, review; agy code theo mức `standard` (mặc định), `advanced` (state phức tạp, kéo thả, nhiều file liên quan) hoặc `complex` (cần thiết kế chuẩn chỉnh, rất phức tạp); Claude tự làm khi `AGY_ALL_FAILED`. Model/effort từng mức: `models.conf` trong thư mục skill.
- **Bug logic FE** (state, event handler, data flow, validation, API, crash; giao diện không đổi): Claude tự sửa như bình thường (systematic-debugging/TDD), không gọi agy. Trước khi sửa file FE thì `touch .claude/.fe-bugfix-<id>` cho hook, xoá khi xong.
- Hook `require-agy.sh` chặn sửa file FE khi chưa có marker `.claude/.agy-ran-*` hoặc `.claude/.fe-bugfix-*`.
- **writing-plans:** chỉ gắn nhãn `[FE → fe-via-agy]` cho task tạo/chỉnh giao diện (vd `### Task 3: Login form [FE → fe-via-agy]`); task sửa bug logic FE không gắn nhãn. Task có nhãn chạy tuần tự.
- **subagent-driven-development / executing-plans:** khi dispatch subagent cho task có nhãn này, prompt giao việc phải ghi rõ: "Dùng skill fe-via-agy: agy code trước (mức standard/advanced/complex theo skill), bạn review/fix; chỉ tự code khi AGY_ALL_FAILED. Không commit, để workflow Superpowers commit." Không dispatch song song hai task FE. Khi tự chạy inline (executing-plans), bước implement của task FE cũng theo `fe-via-agy`.
- **TDD:** test do Claude viết trước (RED), agy chỉ viết implementation cho test pass.
