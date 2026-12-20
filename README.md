# klang

klang 是一门底层系统语言：显式优先，隐式付费。完整语言规范见 [docs/spec-v1.1.md](docs/spec-v1.1.md)。

当前仓库是 klang 工具链的里程碑 1（垂直切片）：用 Zig 0.17.1 实现的 `klang` 命令行工具，包含最小编译链路与格式化器。

## 怎么跑

前置：Zig 0.17.1 在 `PATH` 中（提供 `zig build` 与 `zig cc`）。

```bash
zig build                 # 构建并安装 zig-out/bin/klang
zig build test            # 运行单元测试 + CLI 端到端测试
zig fmt --check src tests build.zig
```

试跑示例：

```bash
cd examples/hello
../../zig-out/bin/klang run    # 输出 Hello, klang!
```

## 命令

| 命令 | 说明 |
|---|---|
| `klang version` | 输出版本 `klang 0.1.0-dev` |
| `klang build` | 读取当前目录 `klang.mod` + `main.klang`，生成 `.klang/out/<name>.ll` 并用 `zig cc` 编译链接 |
| `klang run` | 构建并运行产物，透传退出码 |
| `klang test` | 发现 `*_test.klang` 与 `test/` 下 `.klang` 文件，逐个编译运行；退出码 0 记 `ok`，否则 `FAIL` |
| `klang fmt [-d\|-w] <path>...` | 默认输出格式化结果；`-d` 输出 diff 且有改动时退出码 1；`-w` 写回；目录会递归处理 `.klang` 文件 |

## 当前语言子集

```klang
fn main() void {
    std.io.println("Hello, klang!")
}
```

- 语句无分号；`//` 行注释；字符串支持 `\n \r \t \\ \" \0`。
- `klang.mod` 支持 `module <path>` 与 `version <v>`。
- `klang fmt` 规则：4 空格缩进、`{` 不换行、运算符/逗号后空格、去分号、末尾单换行；行宽 100 当前无可折行结构。

## 架构

- 前端：`src/lexer.zig` → `src/parser.zig`（AST 见 `src/ast.zig`）→ `src/sema.zig`。
- 后端：`src/codegen.zig` 输出 LLVM IR 文本，`src/driver.zig` 调用 `zig cc` 编译链接（系统 clang 缺 MSVC 运行库）。
- 工具链：`src/main.zig`（CLI）、`src/driver.zig`（build/run/test/fmt）、`src/mod.zig`（klang.mod）、`src/fmt.zig`（格式化与 diff）。
- 测试：各模块内单元测试 + `tests/e2e.zig`（黑盒调用已安装的 `klang` 可执行文件）。

## 已知限制

- 仅支持 `fn main() void` 与 `std.io.println("...")`，其它语法会给出明确报错。
- 不支持变量、表达式、多函数、import、`klang.lock`、`klang_path`、`build.klang`、交叉编译。
- Windows 下编译产物经 C 运行时管道输出时行尾为 CRLF（控制台显示正常）。
