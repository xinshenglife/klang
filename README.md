# klang

klang 是一门底层系统语言：显式优先，隐式付费。完整语言规范见 [docs/spec-v1.1.md](docs/spec-v1.1.md)。

当前仓库是 klang 工具链的里程碑 2：用 Zig 0.17.1 实现的 `klang` 命令行工具，进程内调用 LLVM-C API 完成后端优化与目标文件生成。

## 怎么跑

前置：Zig 0.17.1 在 `PATH` 中（提供 `zig build` 与 `zig cc`）；LLVM 开发文件可用（`LLVM_LIB_DIR` 指向含 `LLVM-C.lib` 的目录，默认 `C:\Users\hello\scoop\apps\llvm\current\lib`）。

```bash
zig build                 # 构建并安装 zig-out/bin/klang 与 LLVM-C.dll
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
| `klang build` | 读取当前目录 `klang.mod` + `main.klang`，生成 `.klang/out/<name>.ll`、`.obj` 并链接为可执行文件 |
| `klang run` | 构建并运行产物，透传退出码 |
| `klang test` | 发现 `*_test.klang` 与 `test/` 下 `.klang` 文件，逐个编译运行；退出码 0 记 `ok`，否则 `FAIL` |
| `klang fmt [-d\|-w] <path>...` | 默认输出格式化结果；`-d` 输出 diff 且有改动时退出码 1；`-w` 写回；目录会递归处理 `.klang` 文件 |

## 当前语言子集

```klang
fn fib(n: i32) i32 {
    if (n < 2) {
        return n
    }
    return fib(n - 1) + fib(n - 2)
}

fn main() void {
    var i: i32 = 0
    while (i < 5) {
        std.io.println(fib(i))
        i += 1
    }
}
```

- 类型：`void`、`bool`、`i8..i128`、`u8..u128`、`usize`、`isize`、`[]const u8`。
- 语句无分号；`//` 行注释；字符串支持 `\n \r \t \\ \" \0`。
- 支持 `const`/`var`、算术/比较/逻辑（短路）表达式、多函数与递归、`if/else if/else`、`while`、`return`、`defer`（块级逆序执行，覆盖 return）、方法调用糖 `x.f(y)` → `f(x, y)`。
- `std.io.println` 支持字符串、布尔与 ≤64 位整数。
- `klang.mod` 支持 `module <path>` 与 `version <v>`。
- `klang fmt` 规则：4 空格缩进、`{` 不换行、运算符/逗号/冒号空格规范、去分号、保留源码换行、末尾单换行。

## 架构

- 前端：`src/lexer.zig` → `src/parser.zig`（AST 见 `src/ast.zig`）→ `src/sema.zig`。
- 后端：`src/codegen.zig` 生成 LLVM IR 文本；`src/llvm_c.zig` 经 LLVM-C API 解析、验证、运行 `mem2reg,instcombine,simplifycfg` 并输出目标文件；`src/driver.zig` 调用 `zig cc` 链接。
- 工具链：`src/main.zig`（CLI）、`src/driver.zig`（build/run/test/fmt）、`src/mod.zig`（klang.mod）、`src/fmt.zig`（格式化与 diff）。
- 测试：各模块内单元测试 + `tests/e2e.zig`（黑盒调用已安装的 `klang` 可执行文件）。

## 已知限制

- 尚未支持结构体、数组/切片变量与索引、指针、`switch`、错误集/`Result`/`Optional`、`for`/迭代器、接口、`comptime`/泛型、模块/import、`klang.lock`、`klang_path`、`build.klang`、线程/协程、浮点类型。
- `std.io.println` 不支持 128 位整数。
- 链接阶段依赖 `zig cc` 提供的 C 运行时；LLVM 后端目前只覆盖 x86_64。
- Windows 下编译产物经 C 运行时管道输出时行尾为 CRLF（控制台显示正常）。
