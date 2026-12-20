# AGENTS.md

本文件给 AI 协作者读；人读说明见 README.md。执行依据以本文件为准。

## 目标

按 `docs/spec-v1.1.md` 实现 klang 语言编译器与工具链。当前处于里程碑 1（垂直切片）：Zig 0.17.1 实现，LLVM IR 文本 + `zig cc` 编译链接，跑通 hello world 与 `version` / `fmt` / `test` / `build` / `run`。

## 边界（里程碑 1 已实现）

- 源语言子集：仅 `fn main() void { std.io.println("...") }`，可多条 println；字符串转义 `\n \r \t \\ \" \0`（禁止 NUL）；支持 `//` 行注释。
- 语句**无分号**（§20 优先，全篇带分号的示例视为待修正）；解析器遇 `;` 报 `semicolons are not allowed in klang`，`klang fmt` 删除分号。
- `klang.mod` 仅支持 `module` 与 `version` 两条指令；其它指令报错。
- `klang test`：测试文件 = `*_test.klang` 或 `test/` 目录下的 `.klang`，按独立 klang 程序编译运行，退出码 0 即通过。
- 产物目录 `.klang/out/`：`<模块路径最后一段>.ll` 与同名可执行文件（Windows 带 `.exe`）。
- 后端：生成 LLVM IR 文本（`std.io.println` 降级为 `@puts`），调用 `zig cc` 编译链接（系统 clang 缺 MSVC 运行库无法链接）。

## 非目标（当前里程碑不做）

变量/类型声明/表达式/多函数/参数、Result/Optional/interface/comptime/defer/for/switch/import、`klang.lock`/`klang_path`/alias、`build.klang`、`-Dtarget` 交叉编译、增量编译、调试信息、除 `std.io.println` 外的标准库、`vet/get/mod/doc/list`。

## 命令

- 构建：`zig build`
- 全量门禁（单元 + CLI 端到端）：`zig build test`
- Zig 源码格式检查：`zig fmt --check src tests build.zig`
- 运行示例：在 `examples/hello` 下执行 `../../zig-out/bin/klang run`（Windows 为 `..\..\zig-out\bin\klang.exe run`）
- 门禁全绿后允许本地提交：`git add -A && git commit -m "..."`；**禁止 `git push`**。

## 禁忌

- 禁止推送远程仓库、禁止 `push --force`、禁止 `reset --hard` 丢弃改动。
- 禁止跳过或弱化测试断言来换取绿灯；断言只许加强。
- 禁止新增外部依赖（Zig 标准库与 `zig cc` 之外）。
- 禁止破坏已冻结决策：无分号、产物目录 `.klang/out/`、`klang.mod` 指令集。
- 禁止混入与当前目标无关的重构。

## 分层

- `src/lexer.zig`：词法，输出 Token（含注释）与诊断。
- `src/ast.zig`：语法树结构。
- `src/parser.zig`：语法分析，拒绝分号与不支持结构。
- `src/sema.zig`：语义检查（仅允许 `fn main() void` 与 `std.io.println`）。
- `src/codegen.zig`：LLVM IR 文本生成。
- `src/fmt.zig`：规范化格式化与行级 LCS diff。
- `src/mod.zig`：`klang.mod` 解析与产物名推导。
- `src/driver.zig`：`build`/`run`/`test`/`fmt` 工具链流程。
- `src/main.zig`：CLI 参数解析与退出码。
- `tests/e2e.zig`：调用已安装 `zig-out/bin/klang` 的 CLI 端到端用例。
- `docs/spec-v1.1.md`：语言规范归档。
