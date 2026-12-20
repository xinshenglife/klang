# AGENTS.md

本文件给 AI 协作者读；人读说明见 README.md。执行依据以本文件为准。

## 目标

按 `docs/spec-v1.1.md` 实现 klang 语言编译器与工具链。当前处于里程碑 2：Zig 0.17.1 实现，进程内 LLVM-C API 完成 IR 解析/验证/优化/目标文件生成，`zig cc` 负责链接；支持核心语句、表达式、函数、控制流与 `defer`。

## 边界（里程碑 2 已实现）

- 类型：`void`、`bool`、`i8/i16/i32/i64/i128`、`u8/u16/u32/u64/u128`、`usize`(=u64)、`isize`(=i64)、`[]const u8`。
- 声明：`var name: Type = expr`、`const name: Type = expr`；省略类型时由初始化表达式推断（整数字面量推断为 `i64`）。
- 表达式：整数字面量（十进制、`0x`、`0b`、下划线）、布尔、字符串、标识符、一元 `-` `!`、算术 `+ - * / %`、比较 `== != < <= > >=`、逻辑 `&& ||`（短路）、括号、函数调用、方法调用糖 `x.f(...)` → `f(x, ...)`。
- 语句：声明、赋值与复合赋值 `= += -= *= /= %=`、`if/else if/else`、`while`、`return`、`defer`（块级作用域，逆序执行，覆盖 return 路径）、嵌套块、表达式语句（仅函数调用）。
- 函数：多函数、参数与返回值、递归、前向引用；`main` 必须为 `fn main() void` 且无参数；非 void 函数必须保证有返回路径。
- 标准库入口：`std.io.println(x)` 支持字符串、布尔、≤64 位整数（字符串经 `printf("%.*s\n")`，布尔经 `puts`，整数经 `printf` 格式化）。
- 语句**无分号**（§20 优先，全篇带分号的示例视为待修正）；解析器遇 `;` 报错，`klang fmt` 删除分号。
- `klang.mod` 仅支持 `module` 与 `version` 两条指令；其它指令报错。
- `klang test`：测试文件 = `*_test.klang` 或 `test/` 目录下的 `.klang`，按独立 klang 程序编译运行，退出码 0 即通过。
- 产物目录 `.klang/out/`：`<name>.ll`、`<name>.obj`、`<name>.exe`（模块路径最后一段为 `<name>`）。
- 后端：`src/codegen.zig` 生成 LLVM IR 文本，`src/llvm_c.zig` 通过 LLVM-C API 解析、验证、运行 `mem2reg,instcombine,simplifycfg` 并生成目标文件，`src/driver.zig` 调用 `zig cc` 链接。

## 非目标（当前里程碑不做）

结构体、数组/切片变量与索引、指针、`switch`、错误集/`Result`/`Optional`、`for`/迭代器、接口、`comptime`/泛型、模块/import、`klang.lock`/`klang_path`、`build.klang`、线程/协程、浮点类型（解析后报错）、128 位整数的 `std.io.println`。

## 命令

- 构建：`zig build`
- 全量门禁（单元 + CLI 端到端）：`zig build test`
- Zig 源码格式检查：`zig fmt --check src tests build.zig`
- 运行示例：在 `examples/hello` 下执行 `../../zig-out/bin/klang run`（Windows 为 `..\..\zig-out\bin\klang.exe run`）
- LLVM 依赖：读取环境变量 `LLVM_LIB_DIR`（未设置时回退 `C:\Users\hello\scoop\apps\llvm\current\lib`）；构建会链接 `LLVM-C.lib` 并把 `LLVM-C.dll` 安装到 `zig-out/bin/`。
- 门禁全绿后允许本地提交：`git add -A && git commit -m "..."`；**禁止 `git push`**。

## 禁忌

- 禁止推送远程仓库、禁止 `push --force`、禁止 `reset --hard` 丢弃改动。
- 禁止跳过或弱化测试断言来换取绿灯；断言只许加强。
- 禁止新增 Zig 标准库与 LLVM-C 之外的外部依赖。
- 禁止破坏已冻结决策：无分号、产物目录 `.klang/out/`、`klang.mod` 指令集、`usize/isize` 为 64 位、无类型整数字面量变量推断 `i64`。
- 禁止混入与当前目标无关的重构。

## 分层

- `src/lexer.zig`：词法，输出 Token（含注释、关键字、运算符、整数/字符串字面量）与诊断。
- `src/ast.zig`：语法树结构。
- `src/parser.zig`：语法分析，拒绝分号与不支持结构。
- `src/sema.zig`：类型检查、作用域、函数签名、返回路径、调用解析（记录到 `Checked`）。
- `src/codegen.zig`：LLVM IR 文本生成（alloca/SSA、控制流、defer、`printf`/`puts` 降级）。
- `src/llvm_c.zig`：LLVM-C API 绑定：解析 IR、验证、优化、生成目标文件。
- `src/fmt.zig`：规范化格式化与行级 LCS diff。
- `src/mod.zig`：`klang.mod` 解析与产物名推导。
- `src/driver.zig`：`build`/`run`/`test`/`fmt` 工具链流程。
- `src/main.zig`：CLI 参数解析与退出码。
- `tests/e2e.zig`：调用已安装 `zig-out/bin/klang` 的 CLI 端到端用例。
- `docs/spec-v1.1.md`：语言规范归档。
