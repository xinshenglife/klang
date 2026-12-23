# klang 语言语义、构建系统与 LLVM 后端规范（最终版 v1.1）

> **定位**：底层系统语言。显式优先，隐式付费。  
> **路线**：语义冻结（错误、可选、接口、内存、线程/协程、模块、控制流）> 标准库和构建系统 > 后端替代和编译优化。  
> **目标**：Zig 的显式哲学 + Rust 的错误/可选契约 + Go 的接收者可读性和模块工具链 + 统一 interface 收口 + 全库层并发模型 + 约定优先构建。  
> **本版新增**：LLVM 后端需要补充的语义降级规范。

---

## 目录

1. 设计原则
2. 基础语法与变量
3. 类型系统
4. 函数
5. 错误处理：`Result(T, E)`
6. 可选值：`Optional(T)`
7. 方法：外置 + 接收者语法糖
8. 接口：`interface` + 显式构造
9. 组合：comptime + 显式约束
10. 内存模型：显式 Allocator + `defer`
11. 控制流
12. 类型转换
13. 多线程：`std.thread`
14. 协程：`std.task` 与 `std.async`
15. 项目结构与模块系统
16. `klang.mod` / `klang.lock` / `klang_path`
17. import 规则
18. 构建系统
19. 工具链命令
20. 格式化：`klang fmt`
21. LLVM 后端语义降级规范
22. 语义冻结清单
23. 路线图
24. 与 Zig / Rust / Go 对比

---

## 1. 设计原则

1. **显式是默认，隐式必须付费。**
2. **错误是类型，签名即契约。**
3. **传播是控制流，不是语法糖。**
4. **可选是类型，不是语法记号。**
5. **方法不是语言实体，接收者语法是糖。**
6. **接口显式构造，满足关系写出来。**
7. **vtable 是布局细节，不暴露为语法。**
8. **comptime 检查，约束写在签名里。**
9. **分配显式，清理显式，只有 `defer`。**
10. **线程和协程是标准库，不是语言关键字。**
11. **转换是普通函数，没有 `@` 内建。**
12. **绑定显式声明，不用管道符捕获。**
13. **可发现性靠工具链，不靠语言绑定。**
14. **语义冻结 > 标准库/构建 > 后端优化。**

---

## 2. 基础语法与变量

```klang
// hello.klang
fn main() Result(struct {}, ProcessError) {
    std.io.println("Hello, klang!")
    return .{ .ok = .{} }
}
```

```bash
klang build
klang run
klang build -Dtarget=aarch64-linux
```

### 变量

```klang
const x: i32 = 42        // 常量
var y: i32 = 0           // 可变
var z: i32 = 10          // 必须显式写类型
```

- 值绑定（`var` / `const`）必须显式写类型 `: T`，不做类型推断、不猜测类型；省略类型由编译器报错。
- 类型声明（`const Name = struct/error/interface/...`）不是值绑定，不使用 `: type` 标注。
- 函数参数与返回值、结构体字段、`for` 绑定同样必须显式写类型；数字/字符串等字面量必须出现在有明确期望类型的位置，无期望类型的字面量表达式报错。
- 语句无分号，使用换行分隔；`;` 是语法错误。

### 变量作用域与重复声明

禁止在内部作用域声明与任何外部作用域同名的变量：块、`if`/`else`、`while`、`for` 循环体、`switch` 捕获分支与闭包体都属于内部作用域；函数参数、`for` 元素/索引绑定、`switch` 捕获变量与闭包参数同样视为该作用域内的变量声明。同一作用域内重复声明也非法。

```klang
var x: i32 = 1
{
    x = 2                   // 合法：对已声明变量的重新赋值
}
{
    const x: i32 = 3        // 非法：内部作用域重新声明同名变量
    std.io.println(x)
}
```

- `var` 变量的重新赋值（包括在内部作用域对可访问的外层变量赋值）合法。
- 内部作用域重新声明同名变量（无论 `var` 还是 `const`，包括参数/`for` 绑定/`switch` 捕获/闭包参数与外部变量同名）报 `redeclaration of '<name>' in inner scope is not allowed`。
- 同一作用域内重复声明同名变量报 `redefinition of '<name>'`；并列的兄弟作用域可各自声明同名变量。

### 未初始化占位 `undefined`

```klang
var buf: [4096]u8 = undefined   // 仅允许：var 声明 + 显式类型注解
var x: i32 = undefined
x = 7
```

- `undefined` 只用于 `var name: T = undefined` 的变量未初始化占位；读取前必须完成初始化，否则报 `use of uninitialized variable '<name>'`。
- 初始化判定采用路径敏感检查：整体赋值 `x = ...`、对字段/索引赋值（如 `buf[0] = 65`、`s.field = ...`）或对可变量取地址 `&x` 后视为已初始化；复合赋值 `+=` 等先读后写，未初始化时同属非法读取。
- `if`/`else` 分支必须所有继续执行的路径都完成初始化，之后才视为已初始化；`switch` 各继续分支同样按合并规则处理；循环体中的赋值在循环后保留初始化状态。
- 其他任何位置禁止使用 `undefined`：`const` 绑定、赋值右值、函数参数/返回值、结构体/数组/元组字段、嵌套在其他表达式中，均由编译器报错。
- 抽象类型注解（`Task`、`Result(Task, ...)`、迭代器）不允许用 `undefined` 占位。

无隐式类型转换、无隐式分配、无隐式控制流。

---

## 3. 类型系统

### 基本类型

```klang
i8 i16 i32 i64 i128
u8 u16 u32 u64 u128
f16 f32 f64 f128
bool
```

### 空结构体 `struct {}`

语言没有 `void` 特权类型。无返回值、空载荷统一用空结构体类型 `struct {}` 表达，其唯一值写作 `.{}`：

```klang
const v: struct {} = .{}
var w: struct {} = .{}
w = v
```

- `void` 既不是类型名也不是值标识符，使用 `void` 报未定义错误。
- 空结构体只能作为变量值、函数返回值、`Result` 的 `ok` 载荷（如 `Result(struct {}, ProcessError)`）等空的占位类型；不能作为结构体字段、函数参数、数组/切片/指针/元组元素、`Optional` 载荷或容器元素类型。
- 空结构体字面量 `.{}` 不允许携带字段。

### 切片与数组

```klang
[]T              // 切片：指针 + 运行时长度的视图
[N]T             // 固定长度数组：N 是 comptime 常量
*T  *const T     // 指针
```

```klang
const arr: [4]i32 = .{1, 2, 3, 4}
const s: []i32 = arr[0..]
const p: *[4]i32 = &arr
```

`[N]T` 读作“长度 N 的 T 数组”，长度在前。没有 `[T; N]` 风格。

### 错误集

```klang
const ParseError = error{Empty, InvalidChar, TooLong}
```

错误集是类型层面的联合，显式声明，不靠函数体推断。

### 可选值与错误结果

```klang
Optional(T)     // 标准库泛型
Result(T, E)    // 标准库泛型
```

没有 `?T` 语法，没有 `!T` 语法。

---

## 4. 函数

```klang
fn add(a: i32, b: i32) i32 {
    return a + b
}

fn log(msg: []const u8) struct {} {
    std.io.println(msg)
    return .{}
}

fn parse(src: []const u8) Result(i32, ParseError) {
    if (src.len == 0) return .{ .err = .Empty }
    return .{ .ok = 42 }
}
```

### 入口函数 `main`

可执行项目的入口只允许一种签名（无参数，不可为泛型或 comptime 函数）：

- `fn main() Result(struct {}, ProcessError)`：必须显式返回；返回 `.ok` 时进程退出码为 0；返回 `.err` 时运行时按下述规则输出到 stderr 并按 `code` 退出。
- `fn main() struct {}` 及其他返回类型均由编译器报错。

`ProcessError` 是标准库内建的进程边界错误结构：

```klang
const ProcessError = struct {
    tag: error{Usage, NotFound, Io, Failed},  // 统一分类
    code: u8,                                 // 进程退出码，1..255
    message: []const u8,                      // stderr 消息
}
```

- `Result(struct {}, ProcessError)` 入口必须保证每条路径显式返回：成功必须写 `return .{ .ok = .{} }`（进程退出码 0），失败必须写 `return .{ .err = .{ .tag = ..., .code = ..., .message = ... } }`；执行到函数体末尾未返回、或使用不带值的裸 `return` 均由编译器报错。
- `.err` 时运行时在函数内 `defer` 执行完成后刷新 stdout，并向 stderr 输出 `error: <Tag>: <message>`（`message` 为空时输出 `error: <Tag>`），随后以 `code` 作为退出码结束；`code` 为 0（越界）时归一为 1。
- 领域错误（如 `ReadError`、`ThreadError`、`http.Error`）必须在 `main` 内显式映射为 `ProcessError`，不做隐式转换。
- 常见 `fn main() struct {}`、`fn main()` 无返回值声明、`fn main() i32` 等其他返回类型由编译器报错；

---

## 5. 错误处理：`Result(T, E)`

`Result` 由标准库 prelude（[src/std/prelude.klang](../src/std/prelude.klang)）用语言级 comptime 类型函数定义，编译器将其 `union(enum)` 布局 lowering 为内建泛型表示：

```klang
pub fn Result(comptime T: type, comptime E: type) type {
    return union(enum) {
        ok: T,
        err: E,
    }
}
```

- `union(enum)` 是类型表达式，`type` 可作为 comptime 函数的返回类型；`Result`/`Optional` 的定义来自 prelude 源码，而不是在 `resolveType` 中按名称硬编码。
- 编译器的内建泛型 lowering 识别 `ok`/`err` 与 `some`/`none` 两种 union 布局，并保留 `Result(T, E)`/`Optional(T)` 的类型显示与组合子语义。

### 错误集显式写在签名里

```klang
const ParseError = error{Empty, InvalidChar, TooLong}

fn parse(src: []const u8) Result(i32, ParseError) {
    if (src.len == 0) return .{ .err = .Empty }
    return .{ .ok = 42 }
}
```

### 传播：显式 `switch` + `return`

没有 `try`、没有 `?`、没有 `catch`。

```klang
fn process(src: []const u8) Result(i32, ParseError | IoError) {
    const r: Result(i32, ParseError) = parse(src)
    const v: i32 = switch (r) {
        .ok => |val| val,
        .err => |e| return .{ .err = e },
    }
    return .{ .ok = v + 1 }
}
```

### 穷尽匹配

```klang
switch (parse(src)) {
    .ok => |v| std.io.println("ok"),
    .err => |e| switch (e) {
        .Empty => std.io.println("empty"),
        .InvalidChar => std.io.println("bad char"),
        .TooLong => std.io.println("too long"),
    },
}
```

### 错误可带 payload

```klang
const ParseError = struct {
    tag: error{Empty, InvalidChar},
    pos: usize,
}

fn parse(src: []const u8) Result(i32, ParseError) { ... }
```

组合子（`Result.map`、`map_err`、`or_else`、`context`）在标准库，不在语法里。

---

## 6. 可选值：`Optional(T)`

和 `Result` 同一模式：定义在标准库 prelude 中，由语言级 `comptime` 类型函数与 `union(enum)` 表达，编译器 lowering 为内建泛型表示；无 `?T` 语法，无 `orelse` 糖。

```klang
pub fn Optional(comptime T: type) type {
    return union(enum) {
        some: T,    // 有 payload 变体，payload 类型 T
        none,       // 无 payload 变体，不写类型
    }
}
```

```klang
fn find(items: []const i32, target: i32) Optional(usize) {
    for items as v: i32, i: usize {
        if (v == target) return .{ .some = i }
    }
    return .{ .none }
}

const idx: Optional(usize) = find(items, 42)
const value: usize = switch (idx) {
    .some => |i| i,
    .none => return,
}
```

组合子：

```klang
const v: usize = Optional.unwrapOr(idx, 0)
const mapped: Optional(usize) = Optional.map(idx, fn(i: usize) usize { return i * 2 })
const has_value: bool = Optional.isSome(idx)
const is_empty: bool = Optional.isNone(idx)
const n: usize = Optional.mapOr(idx, 0, fn(i: usize) usize { return i + 1 })
```

`Optional(T)` 和 `Result(T, E)` 语义分离：可选是“有/无”，错误是“成功/失败”。

---

## 7. 方法：外置 + 接收者语法糖

方法不是语言实体，是普通顶层函数。

```klang
// 两种写法完全等价
fn len(self: []const u8) usize { return self.len }
fn (self: []const u8) len() usize { return self.len }

const n: usize = "hello".len()   // 展开为 len("hello")
```

### 规则

- 无 `impl` 块、无孤儿规则、无同包约束；
- 任何模块都能给任何类型写函数；
- `x.f()` 解析顺序：当前模块 → 导入模块 → 显式限定 `mod.f(x)`；
- 歧义即编译错误，要求显式模块路径；
- 接收者语法是纯糖，展开为普通函数调用，不改控制流；
- 可发现性靠工具链：文档和 IDE 补全按接收者类型聚合。

---

## 8. 接口：`interface` + 显式构造

### 8.1 声明

```klang
interface Reader {
    fn read(self: *Self, buf: []u8) Result(usize, ReadError)
    fn close(self: *Self) struct {}
}
```

`Self` 是占位类型，表示“实现者自己”。interface 不携带数据、不参与继承、不要求 `implements` 声明。

### 8.2 满足关系显式构造

```klang
const r: Reader = Reader.from(File, &file)
```

`Reader.from(T, value)` 是标准库构造器。编译器在**构造点**检查：

- `T` 是否有 `read(self: *T, buf: []u8) Result(usize, ReadError)`；
- `T` 是否有 `close(self: *T) struct {}`；
- 接收者、参数、返回类型是否匹配。

检查通过 → 生成 vtable，返回 `Reader` 值。失败 → 编译错误，指向 `Reader.from` 这一行。

```text
error: type 'NotAReader' does not satisfy interface 'Reader'
  missing method: read(self: *NotAReader, buf: []u8) Result(usize, ReadError)
  missing method: close(self: *NotAReader) struct {}
note: interface construction at main.klang:5
```

### 8.3 动态分发

```klang
fn readAll(r: Reader, allocator: std.mem.Allocator) Result([]u8, ReadError) {
    var list: std.ArrayList(u8) = std.ArrayList(u8).init(allocator)
    defer list.deinit()

    var buf: [4096]u8 = undefined
    while (true) {
        const n: usize = switch (r.read(buf[0..])) {
            .ok => |v| v,
            .err => |e| return .{ .err = e },
        }
        if (n == 0) break
        const appended: Result(struct {}, AllocError) = list.appendSlice(buf[0..n])
        switch (appended) {
            .ok => {},
            .err => return .{ .err = .IoFailed },
        }
    }
    const owned: Result([]u8, AllocError) = list.toOwnedSlice()
    return switch (owned) {
        .ok => |slice| .{ .ok = slice },
        .err => .{ .err = .IoFailed },
    }
}
```

```klang
fn main() Result(struct {}, ProcessError) {
    var file: File = File{ .fd = 3, .closed = false }
    const r1: Reader = Reader.from(File, &file)
    const data1: Result([]u8, ReadError) = readAll(r1, allocator)

    var mem: MemoryReader = MemoryReader{ .data = "hello", .pos = 0 }
    const r2: Reader = Reader.from(MemoryReader, &mem)
    const data2: Result([]u8, ReadError) = readAll(r2, allocator)

    return .{ .ok = .{} }
}
```

`readAll` 只依赖 `Reader` 抽象；`File` 和 `MemoryReader` 没有继承、没有 `implements`；两个构造点显式写出满足关系；`r.read(...)` 走 vtable。

### 8.4 静态分发

```klang
fn readAllStatic(comptime R: type where R: Reader, r: *R, allocator: std.mem.Allocator) Result([]u8, ReadError) {
    var list: std.ArrayList(u8) = std.ArrayList(u8).init(allocator)
    defer list.deinit()

    var buf: [4096]u8 = undefined
    while (true) {
        const n: usize = switch (r.read(buf[0..])) {
            .ok => |v| v,
            .err => |e| return .{ .err = e },
        }
        if (n == 0) break
        const appended: Result(struct {}, AllocError) = list.appendSlice(buf[0..n])
        switch (appended) {
            .ok => {},
            .err => return .{ .err = .IoFailed },
        }
    }
    const owned: Result([]u8, AllocError) = list.toOwnedSlice()
    return switch (owned) {
        .ok => |slice| .{ .ok = slice },
        .err => .{ .err = .IoFailed },
    }
}
```

```klang
var file: File = File{ .fd = 3, .closed = false }
const data1: Result([]u8, ReadError) = readAllStatic(File, &file, allocator)        // 编译期展开，直接调 File.read
var mem: MemoryReader = MemoryReader{ .data = "hello", .pos = 0 }
const data2: Result([]u8, ReadError) = readAllStatic(MemoryReader, &mem, allocator) // 编译期展开
```

### 8.5 规则

- vtable 不暴露为语法，由 interface 声明统一生成；
- 布局跨模块 ABI 稳定；
- 动态接口值必须通过 `Interface.from(T, value)` 显式构造，不能隐式转换为接口值；构造点检查 `T` 的方法集，错误在构造点暴露；
- 静态 `where T: Interface` 约束按方法集结构化匹配，不要求 `implements` 声明；匹配失败在泛型实例化点报错；
- 动态分发用接口值（vtable），静态分发用 `where` 约束的单态化调用；
- 编译器检查方法集，工具链聚合“类型实现了哪些 interface”。

### 8.6 为什么显式构造

| | Go 隐式接口 | klang 显式构造 |
|---|---|---|
| 动态接口值 | 编译器结构化匹配，代码不写 | 必须写 `Reader.from(T, value)` 显式构造 |
| 满足点 | 不可见，改签名可能悄悄破坏 | 动态构造点显式，改签名在构造点报错 |
| 工具链聚合 | 难 | 扫描 `Interface.from(T, ...)` 即可 |
| 多版本接口 | 无版本概念 | 构造点可追踪来源版本 |
| 误用风险 | 同名方法可能意外满足 | 必须显式构造，不会意外满足 |

---

## 9. 组合：comptime + 显式约束

```klang
interface Ordered {
    fn gt(self: Self, other: Self) bool
}

fn max(comptime T: type where T: Ordered, a: T, b: T) T {
    return if (a.gt(b)) a else b
}
```

### 规则

- 约束写在签名里，不藏在函数体；
- 静态结构化契约：`where T: Interface` 不要求 `implements`，按方法集（方法名、接收者形式、参数与返回类型，含 `Self`/关联类型一致性）匹配即满足；与 §8 的动态接口值不同，`where` 不要求 `Interface.from`，直接单态化静态分发；
- 编译器在泛型实例化点检查，工具链聚合；
- 没有宏、没有字符串拼接代码生成；
- comptime 是部分求值，不是宏系统。

---

## 10. 内存模型：显式 Allocator + `defer`

```klang
fn buildList(allocator: std.mem.Allocator) Result(List, AllocError) {
    const r: Result(List, AllocError) = List.init(allocator)
    const list: List = switch (r) {
        .ok => |l| l,
        .err => |e| return .{ .err = e },
    }
    defer list.deinit()

    const buf: Result([]u8, AllocError) = allocator.alloc(u8, 1024)
    const b: []u8 = switch (buf) {
        .ok => |v| v,
        .err => |e| {
            list.deinit()
            return .{ .err = e }
        },
    }
    defer allocator.free(b)

    return .{ .ok = list }
}
```

### 规则

- 所有分配显式传 allocator；
- 只有 `defer`：函数返回时执行，无论成功失败；
- 错误路径清理显式写在 `err` 分支，不用 `errdefer`；
- 无隐式分配、无全局 allocator 状态；
- `defer` 是作用域清理，不是 RAII；
- 测试/嵌入式/内核可替换分配策略。

---

## 11. 控制流

### if / while

```klang
if (cond) { ... } else { ... }

var i: usize = 0
while (i < n) {
    // 循环体
    i += 1        // 递增显式写在循环体，无 `while (cond) : (inc)` 糖
}
```

### for：显式绑定，无管道符

```klang
// 单绑定
for items as item: i32 {
    ...
}

// 元素 + 索引
for items as item: i32, idx: usize {
    ...
}

// range
for 0..n as i: usize {
    ...
}

// 并行迭代用标准库组合
const zipped: std.iter.iterator = std.iter.zip(a, b)
for zipped as pair: (i32, []const u8) {
    const x: i32 = pair.0
    const s: []const u8 = pair.1
    ...
}
```

### for 规则

- `as` 引入绑定，读作“把 items 迭代为 item: i32”；
- 变量名和类型都写出来，和 `const x: T` 一致；
- 没有管道符 `|item|`；
- 索引可选：需要时写 `idx: usize`，不需要时不写；
- 绑定类型必须显式写出，不允许用 `_` 推断；
- 禁止 C 风格三表达式 `for (init; cond; inc)`；
- 迭代源：数组/切片/字符串/范围由编译器直接支持；自定义类型采用结构化迭代协议，不要求声明 `Iterable`/`Iterator` 接口。

### 迭代器协议

```klang
fn (self: *Counter) iterate() CounterIter { ... }
fn (self: *CounterIter) next() Optional(i32) { ... }

for counter as item: i32 {
    ...
}
```

- 自定义迭代源必须有 `iterate()` 方法，返回迭代器值；迭代器必须有 `next()` 方法，返回 `Optional(T)`；
- `for` 展开为显式 `iterate()` 与 `next()` 调用；编译器由 `next()` 的返回类型 `Optional(T)` 推导元素类型，并检查与绑定类型 `T` 匹配；
- 接收者支持值、可变指针、只读指针等常规方法接收者形式；
- 索引绑定由编译器在循环中独立计数，不要求迭代器提供索引方法；
- 没有隐式 `.iter()`、没有隐式数组索引；
- `zip`/`enumerate`/`filter`/`map`/`take`/`skip` 是标准库组合子，返回抽象类型 `std.iter.iterator`，不是语法；`for` 可直接迭代这些组合子结果。

### switch

```klang
switch (value) {
    0 => ...,
    1...10 => ...,
    else => ...,
}

const desc: []const u8 = switch (code) {
    200 => "ok",
    404 => "not found",
    else => "unknown",
}
```

无异常、无隐式跳转。

---

## 12. 类型转换

没有 `@intCast`、`@truncate` 这类编译器特殊形式。全部标准库函数。

```klang
const a: i64 = i64.from(x)        // 检查溢出，返回 Result(i64, CastError)
const b: u32 = u32.truncate(z)    // 明确有损，高位丢弃
const c: u32 = u32.bitCast(f)     // 位模式重解释，同尺寸
const d: u8 = u8.wrap(y)          // 模运算截断，不检查
```

| 函数 | 语义 | 溢出/精度行为 |
|---|---|---|
| `T.from(x)` | 从另一个类型构造 `T` | 检查，不可表示则返回 `Result(T, CastError)` |
| `T.truncate(x)` | 截断到 `T` 的位宽 | 明确有损，高位丢弃，返回 `T` |
| `T.bitCast(x)` | 位模式重解释 | 要求同尺寸，无检查，返回 `T` |
| `T.wrap(x)` | 模运算截断 | 不检查，按位宽取模，返回 `T` |

方向由目标类型表达：`T.from(x)` 读作“T 从 x 构造”。

---

## 13. 多线程：`std.thread`

线程是库 API，不是语言关键字。

```klang
fn worker(allocator: std.mem.Allocator, id: usize) Result(struct {}, WorkerError) {
    std.io.println("worker started")
    return .{ .ok = .{} }
}

fn main() Result(struct {}, ProcessError) {
    const t: Result(Thread, ThreadError) = std.thread.spawn(worker, .{allocator, 1})
    const handle: Thread = switch (t) {
        .ok => |h| h,
        .err => |e| return .{ .err = .{ .tag = .Failed, .code = 1, .message = "thread start failed" } },
    }
    const r: Result(struct {}, ThreadError) = handle.join()
    return switch (r) {
        .ok => .{ .ok = .{} },
        .err => |e| .{ .err = .{ .tag = .Failed, .code = 1, .message = "thread join failed" } },
    }
}
```

- `std.thread.spawn(fn, args)` 返回 `Result(Thread, ThreadError)`；
- `Thread.join()` 返回 `Result(struct {}, ThreadError)`；
- 共享数据用显式同步原语：`std.sync.Mutex`、`std.sync.Atomic`、`std.sync.Channel`；
- 没有 `go` 关键字、没有 `spawn` 语法糖。

---

## 14. 协程：`std.task` 与 `std.async`

没有 `go`、没有 `async`、没有 `await` 关键字。协程是标准库类型和函数。

### 14.1 栈式协程（Go 风格）

```klang
fn worker(id: usize) Result(struct {}, TaskError) {
    std.io.println("task running")
    return .{ .ok = .{} }
}

fn main() Result(struct {}, ProcessError) {
    const t: Result(Task, TaskError) = std.task.spawn(worker, .{1})
    const handle: Task = switch (t) {
        .ok => |h| h,
        .err => |e| return .{ .err = .{ .tag = .Failed, .code = 1, .message = "task start failed" } },
    }
    const r: Result(struct {}, TaskError) = handle.join()
    return switch (r) {
        .ok => .{ .ok = .{} },
        .err => |e| .{ .err = .{ .tag = .Failed, .code = 1, .message = "task join failed" } },
    }
}
```

- `std.task.spawn(fn, args)` 返回 `Result(Task, TaskError)`；
- `Task.join()` 等待结果；
- 函数就是普通函数，runtime 管理栈和调度；
- 没有 `go f()` 语法。

### 14.2 Future/Promise 风格

```klang
fn compute(x: i32) Result(i32, ComputeError) {
    return .{ .ok = x * 2 }
}

fn main() Result(struct {}, ProcessError) {
    const fut: std.async.Future(i32) = std.async.start(compute, .{21})

    const doubled: std.async.Future(i32) = std.async.map(fut, fn(v: i32) i32 { return v + 1 })
    const result: Result(i32, AsyncError) = std.async.run(doubled)

    const v: i32 = switch (result) {
        .ok => |val| val,
        .err => |e| return .{ .err = .{ .tag = .Failed, .code = 1, .message = "async failed" } },
    }
    std.io.println("done")
    return .{ .ok = .{} }
}
```

- `std.async.Future(T)` 是标准库泛型类型；
- `std.async.start(fn, args)` 启动计算，返回 Future；
- `std.async.map`、`andThen`、`join`、`race` 是库组合子；
- `std.async.run(fut)` 阻塞当前任务直到完成；
- 没有 `async fn`、没有 `await` 语法变换。

### 14.3 两种风格的关系

- 栈式协程：runtime 切换栈，适合阻塞式代码；
- Future 组合子：显式组合，适合事件驱动、非阻塞；
- 两者共享 `std.runtime` 调度器，可混用；
- 全部是库 API，语言层面没有协程关键字。

---

## 15. 项目结构与模块系统

```text
myapp/
├── klang.mod
├── klang.lock
├── main.klang      // 可执行入口
├── util.klang      // 同模块文件，pub 声明自动可见
└── net/            // 子包
    ├── http.klang
    └── tcp.klang
```

### 规则

- **项目根 = 模块根**，没有 `src/` 强制目录；
- `main.klang` 存在 → 构建可执行文件，产物名默认取模块路径最后一段；
- `lib.klang` 存在 → 构建库，可和 `main.klang` 共存；
- 测试文件：`*_test.klang` 或 `test/` 目录，`klang test` 自动发现；
- 同一模块内，`pub` 声明**自动可见**，不需要 `import`；
- 非 `pub` 声明仅在**定义文件内**可见；
- 子目录是**独立子包**，有自己的可见性边界；
- 子包用完整模块路径 + 相对路径 import；
- 子包不需要自己的 `klang.mod`，继承根模块路径；
- 跨模块才需要 `import`；
- 禁止模块间和子包间循环引用。

### 同模块示例

```klang
// util.klang
pub fn helper(x: i32) i32 {
    return x * 2
}

fn privateHelper(x: i32) i32 {   // 仅 util.klang 内可见
    return x + 1
}
```

```klang
// main.klang
fn main() Result(struct {}, ProcessError) {
    const v: i32 = helper(21)        // 直接用，不需要 import
    std.io.println("done")
    return .{ .ok = .{} }
}
```

### 子包 import

```klang
// main.klang
import "github.com/user1/myapp/net"

fn main() Result(struct {}, ProcessError) {
    const c: net.http.Client = net.http.Client.init()
    ...
    return .{ .ok = .{} }
}
```

---

## 16. `klang.mod` / `klang.lock` / `klang_path`

### 16.1 `klang.mod`

```klang
// klang.mod
module github.com/user1/myapp
version v1.0.0

require (
    github.com/user1/http v1.2.3              // 默认版本，无需别名
    github.com/user1/http v2.0.0 as http2     // 后续版本，必须别名
    github.com/user2/json v0.9.1
    github.com/user2/json v1.1.0 as json2
)

alias (
    http2 = github.com/user1/http v2.0.0
    json2 = github.com/user2/json v1.1.0
)
```

规则：

- `module` 是模块路径，全局唯一，必须与仓库地址一致；
- `version` 是本模块版本；
- `require` 列出直接依赖及版本；
- 同一模块第一次出现：默认版本，import 用完整模块路径；
- 同一模块第二次及以后：必须写 `as <alias>`，否则编译错误；
- `alias` 显式声明别名到「模块路径 + 版本」的映射；
- 别名在项目内唯一，不得与模块路径最后一段冲突；
- 别名只对当前项目有效，不传播给依赖方。

### 16.2 `klang.lock`

由工具链自动生成，不手写。

```klang
// klang.lock
version 1

module github.com/user1/myapp v1.0.0

require (
    github.com/user1/http v1.2.3 h1:abc123...
    github.com/user1/http v2.0.0 h1:def456...
    github.com/user2/json v0.9.1 h1:789ghi...
    github.com/user2/json v1.1.0 h1:012jkl...
)
```

- 记录模块路径 + 版本 + 内容 hash；
- 构建时校验 hash，不匹配即失败；
- lock 文件提交到版本库，保证可复现构建。

### 16.3 `klang_path` 与模块缓存

`klang_path` 是环境变量，默认 `~/.klang`。

```text
$KLANG_PATH/
└── pkg/
    └── mod/
        └── github.com/
            └── user1/
                └── http/
                    ├── v1.2.3/
                    │   ├── klang.mod
                    │   └── src/
                    └── v2.0.0/
                        ├── klang.mod
                        └── src/
```

- 每个版本独立目录，版本之间互不覆盖；
- 同一模块多个版本可共存；
- 内容 hash 校验通过后才写入缓存；
- `klang_path` 可指向共享缓存（CI、团队镜像）。

---

## 17. import 规则

### 17.1 语法

```klang
// 默认版本：用完整模块路径
import "github.com/user1/http"
import "github.com/user1/http/client"
import "github.com/user2/json"

// 后续版本：用别名
import "http2"
import "http2/client"
import "json2"

// 分组
import (
    "github.com/user1/http"
    "github.com/user2/json"
    "http2"
)
```

- import 路径必须写成双引号字符串字面量，上面所有完整路径与别名统一使用引号；
- 无引号路径是语法错误（`expected import path string literal`）；
- 路径不得为空字符串（`import path must not be empty`），不得包含转义序列（`import path must not contain escape sequences`），否则是语法错误。

### 17.2 禁止

```klang
import "github.com/user1/http/v1/client"   // 错误：路径不能带版本
import "github.com/user1/http@v2/client"   // 错误：不用 @ 语法
import github.com/user1/http               // 错误：路径必须加双引号
```

### 17.3 解析规则

1. `import` 路径先查当前项目 `alias`；
2. 命中别名 → 解析为 `模块路径 + 版本`，去 `klang_path` 对应版本目录查找；
3. 不命中别名 → 视为完整模块路径，取该模块的默认版本；
4. 如果模块在 `require` 里只有别名版本、没有默认版本，则用完整路径 import 是错误，必须用别名；
5. 缓存缺失则触发 `klang get`，校验 `klang.lock` 的 hash。

### 17.4 多版本共存语义

- 不同版本的类型不互通：`http2.Client` 和 `http.Client` 是不同类型；
- 跨版本传递值必须显式转换（如果提供了转换函数）；
- 接口跨版本：`http2` 的 interface 不能直接接受 `http` 的值，除非显式适配；
- 编译期按版本隔离：`http v1` 和 `http v2` 的符号在类型系统里带版本身份。

```klang
import "github.com/user1/http"
import "http2"

fn main() Result(struct {}, ProcessError) {
    const c1: http.Client = http.Client.init()       // v1
    const c2: http2.Client = http2.Client.init()      // v2
    // c1 和 c2 不能互相赋值，类型不同
    ...
    return .{ .ok = .{} }
}
```

### 17.5 禁止循环引用

- 模块间：A 依赖 B，B 不能直接或间接依赖 A；
- 子包间：同样检测；
- 同模块内文件不需要 import，`pub` 声明自动可见，无此问题；
- 编译期检测，报错时给出循环路径。

```text
error: circular module dependency
  A -> B -> A
```

---

## 18. 构建系统

### 默认：按约定构建，不需要 `build.klang`

```bash
klang build          # 有 main.klang → 可执行文件；有 lib.klang → 库
klang run            # 构建并运行
klang test           # 发现 *_test.klang 和 test/
klang build -Dtarget=aarch64-linux
klang build -Doptimize=ReleaseFast
```

- `klang.mod` 是唯一必需的模块声明文件；
- `klang.lock` 由工具链生成；
- 目标、优化、调试信息用命令行参数；
- 简单项目不写构建脚本。

### 可选：`build.klang`（复杂场景）

只在多目标、C 互操作、代码生成、资源打包、自定义链接等场景使用。

```klang
// build.klang（可选）
pub fn build(b: *std.Build) struct {} {
    const target: std.Build.Target = b.standardTargetOptions(.{})

    const exe: std.Build.Artifact = b.addExecutable(.{
        .name = "myapp",
        .root_source_file = "main.klang",
        .target = target,
    })

    b.installArtifact(exe)
}
```

- 不是默认文件，没有它也能构建；
- 存在时 `klang build` 优先执行 `build.klang` 的 `build` 函数；
- 是普通 klang 代码，不引入新 DSL。

### 构建流程

```text
klang build
  │
  ├─ 读 klang.mod：模块路径、版本、require、alias
  ├─ 读 klang.lock：精确版本 + hash
  ├─ 解析 import：
  │    ├─ alias 匹配 → 模块路径 + 版本
  │    ├─ 完整路径 → 默认版本，去 klang_path 查
  │    └─ 缺失 → 触发 klang get，校验 hash
  ├─ 检测循环引用
  ├─ 按依赖拓扑排序编译
  └─ 输出产物
```

---

## 19. 工具链命令

```bash
klang build          # 构建当前项目
klang run            # 构建并运行
klang test           # 运行测试
klang fmt            # 格式化代码
klang vet            # 静态检查
klang get <module>@<version>              # 拉取指定版本
klang get <module>@<version> as <alias>   # 拉取并指定别名
klang mod tidy       # 清理未使用依赖，补齐缺失依赖
klang mod download   # 预下载所有依赖
klang doc <pkg>      # 查看文档
klang version        # 版本信息
klang list           # 列出依赖树，显示别名映射
```

### 与 Go 命令对应

| klang | go | 说明 |
|---|---|---|
| `klang build` | `go build` | 构建 |
| `klang run` | `go run` | 运行 |
| `klang test` | `go test` | 测试 |
| `klang fmt` | `gofmt` | 格式化 |
| `klang vet` | `go vet` | 静态检查 |
| `klang get` | `go get` | 拉取/更新依赖 |
| `klang mod tidy` | `go mod tidy` | 清理依赖 |
| `klang mod download` | `go mod download` | 预下载 |
| `klang doc` | `go doc` | 文档 |

---

## 20. 格式化：`klang fmt`

格式化是强制的：`klang fmt` 输出唯一标准格式，CI 里校验。

```klang
fn add(a: i32, b: i32) i32 {
    return a + b
}
```

规则：

- 缩进 4 空格；
- 左花括号不换行；
- 运算符两侧空格；
- 逗号后空格；
- 行宽 100；
- 无分号；
- import 分组排序；
- 不接受风格选项；
- `klang fmt -d` 显示差异，`klang fmt -w` 写回。

---

## 21. LLVM 后端语义降级规范

klang 选择 LLVM 作为后端，不重新发明指令选择和寄存器分配，而是构建一个**klang 语义降级层**：把 klang 的高级语义翻译成 LLVM IR。以下内容必须在阶段 1-2 补齐。

### 21.1 ABI 与数据布局

**聚合类型返回的 ABI**：

- `Result(T, E)` 和 `Optional(T)` 是聚合类型，需要确定：
  - 小尺寸聚合（如 `Result(i32, error)`）是否通过寄存器返回；
  - 大尺寸聚合是否通过 `sret` 隐式指针参数返回；
  - tag 与 payload 的对齐和偏移；
- 错误 tag 的位宽：错误集合并后需要足够的整数类型容纳所有 tag；
- 跨模块 ABI 必须稳定：布局规则写进规范，不同编译器版本生成一致布局。

**vtable 布局**：

```text
interface 值 = { ptr: *anyopaque, vtable: *const VTable }
VTable = { method1: fn(...), method2: fn(...), ... }
```

- 每个 interface 生成一个全局函数指针表结构；
- `interface` 值内部存储 `{ptr, vtable_ptr}`；
- 动态调用通过 GEP 从 interface 值加载 vtable 指针，再间接调用；
- vtable 布局由 interface 声明决定，跨模块稳定。

**C ABI 互操作**：

- `[N]T`、`*T`、`[]T` 的布局必须与 C 结构体对齐；
- `[]T` 是 `{ptr, len}`，和 C 的指针+长度约定一致；
- 外部函数调用遵循目标平台的 C ABI。

### 21.2 `Result` / `Optional` 的降级

- `return .{ .err = e }` 降级为：栈上分配 `Result` 结构体，写入 tag 和 payload，返回；
- `switch` 匹配降级为：条件分支检查 tag，提取 payload；
- 错误集合并 `ParseError | IoError` 映射为足够宽的整数类型，合并后的布局跨模块一致；
- 错误 payload 结构体按普通结构体布局，不特殊处理。

### 21.3 `defer` 与 CFG 构建

- `defer` 需要在函数的所有退出路径（正常返回、错误返回）上执行；
- 后端在构建 CFG 时，在每个基本块的终结指令（`ret`）之前插入 `defer` 清理代码块；
- 多层嵌套作用域需要 cleanup scope 机制管理清理顺序；
- 错误传播是显式 `switch` + `return`，`defer` 清理路径与错误返回路径分离，后端确保无论从哪个分支 `return`，控制流都先经过外层 `defer` 再返回；
- 没有 `errdefer`，错误路径清理显式写在 `err` 分支，后端不特殊处理。

### 21.4 `comptime` 与单态化

`comptime` 求值在**前端/中端**完成，在生成 LLVM IR 之前：

- **编译期解释器**：klang 需要 comptime 求值器，在语义分析和单态化阶段执行 comptime 函数和表达式；
- **单态化**：`fn max(comptime T: type where T: Ordered, ...)` 根据调用点具体类型 `T` 实例化函数体；
- 交给 LLVM 后端的是**已单态化、无泛型参数**的函数；
- comptime 是部分求值，不是宏系统，不生成字符串拼接代码。

### 21.5 并发与协程的底层原语

LLVM 后端不负责调度，但需要为 `std.thread`/`std.task`/`std.async` 提供底层原语：

- **原子操作**：`std.sync.Atomic` 映射到 LLVM 原子指令（`atomicrmw`、`cmpxchg`）；
- **线程局部存储**：`thread_local` 全局变量；
- **栈切换**：栈式协程的 `spawn` 需要运行时分配栈并切换上下文，通过内联汇编或 LLVM 的 `llvm.eh.sjlj`（Setjmp/Longjmp）风格机制实现；
- 后端暴露这些原语供标准库调用，语言层不暴露协程关键字。

### 21.6 调试信息与工具链

- **DWARF 调试信息**：为变量、函数、`Result` 的 tag 和 payload 生成准确调试信息，调试器能正确显示错误值和 `interface` 的具体类型；
- **内联汇编**：支持系统编程（内核、驱动）需要内联汇编；
- LLVM 对某些汇编语法（如 Intel 语法）的支持可能有 bug，后端需要适配或提供自己的汇编器。

### 21.7 明确后置的优化

以下内容**不在阶段 3 之前投入**：

- 增量编译的缓存键：依赖语义稳定的哈希，语义冻结后再做；
- 激进 LTO：语义和 ABI 未冻结前可能暴露布局不兼容，作为后期优化；
- 自托管后端的指令选择：LLVM 已经做得很好，除非有极端性能需求，不在阶段 3 之前投入。

### 21.8 LLVM 后端验收标准

- 语义降级规范写进文档，覆盖 ABI、vtable、`Result`、`defer`、`comptime`、并发原语；
- 样本代码（驱动、网络服务、嵌入式、C 互操作）在 LLVM 后端上跑通；
- 跨模块 ABI 稳定：不同编译单元生成的 `Result`/`interface` 布局一致；
- 调试器能正确显示错误值和 interface 具体类型。

---

## 22. 语义冻结清单

阶段 0 必须冻结：

1. **错误模型**：`Result(T, E)`、错误集显式、无 `try`/`catch`/`?`；
2. **可选模型**：`Optional(T)`，无 `?T` 语法；
3. **接口模型**：`interface` 声明、显式构造、vtable 编译器生成；
4. **内存模型**：显式 allocator、只有 `defer`、无 `errdefer`；
5. **方法模型**：外置函数、接收者语法糖、无孤儿规则；
6. **组合模型**：comptime + `where` 显式约束；
7. **线程/协程模型**：`std.thread`、`std.task`、`std.async`，无语言关键字；
8. **模块模型**：项目根即模块根、`klang.mod`、`klang.lock`、`klang_path`、import 不带版本、多版本别名、禁止循环引用；
9. **类型转换模型**：`T.from`/`T.truncate`/`T.bitCast`/`T.wrap`，无 `@` 内建；
10. **数组/切片模型**：`[N]T`、`[]T`；
11. **控制流模型**：无 `while (cond) : (inc)` 糖；`for ... as ...` 显式绑定，无管道符，无 C 风格三表达式 for；
12. **迭代器协议**：`Iterable` + `Iterator` 接口，`for` 展开为显式调用；
13. **构建模型**：默认按约定构建，`build.klang` 仅复杂场景可选。

验收标准：写一批样本代码（驱动、网络服务、嵌入式、C 互操作），**半年内不需要因语义变化重写**。

---

## 23. 路线图

| 阶段 | 内容 | 验收 |
|---|---|---|
| 0 | 语义冻结：错误、可选、接口、内存、线程/协程、模块、转换、数组、控制流 | 样本代码半年不需因语义重写 |
| 1 | 标准库 + `klang.mod`/`klang.lock`/`klang_path` + 工具链 + `klang fmt` + LLVM 语义降级规范 | 最小生态闭环 |
| 2 | LLVM 后端实现 + 可选 `build.klang` 复杂构建 + 远程缓存 + C 互操作 | 大型工程可用 |
| 3 | 后端替代 + 增量编译 + comptime 优化 | LLVM 先跑稳，语义冻结后再迁 |
| 4 | 1.0 + 稳定承诺 | 只做兼容扩展 |

---

## 24. 与 Zig / Rust / Go 对比

| 特性 | Zig | Rust | Go | klang |
|---|---|---|---|---|
| 错误 | `!T` 推断 | `Result<T, E>` + `?` | `(T, error)` | `Result(T, E)`，无糖 |
| 可选 | `?T` 语法 | `Option<T>` | 多返回值 | `Optional(T)`，无语法 |
| 传播 | `try` 糖 | `?` 糖 + `From` | `if err != nil` | 显式 `switch` + `return` |
| 错误集可见 | 否 | 是 | 是 | 是 |
| 数组 | `[N]T` | `[T; N]` | `[N]T` | `[N]T` |
| 清理 | `defer`/`errdefer` | RAII | `defer` | 只有 `defer`，错误清理显式 |
| 方法 | 自由函数 UFCS | `impl` 块 | 接收者 + 同包 | 外置 + 接收者糖 |
| 接口 | 手写 vtable | trait | 隐式接口 | `interface` + 显式构造 |
| 泛型约束 | comptime 鸭子类型 | trait bound | 无 | `where T: Ordered` |
| 线程 | 标准库 | 标准库 | `go` 关键字 | `std.thread`，无关键字 |
| 协程 | async 语法（重做中） | `async`/`await` 语法 | `go` 关键字 | `std.task` / `std.async`，无关键字 |
| 转换 | `@intCast` 等 | `as`/`From` | 显式 | `T.from`/`T.truncate` 等 |
| for 绑定 | `\|item\|` 管道 | `\|item\|` 管道 | `for i, v := range` | `for x as item: T`，无管道 |
| while 递增 | `while (c) : (i += 1)` | `while` + 循环体 | `for` 三表达式 | 标准 `while`，递增显式 |
| 模块 | `build.zig.zon` | Cargo.toml | go.mod | `klang.mod` + `klang.lock` |
| import 版本 | 无统一 | Cargo 版本解析 | 路径带 `/vN` | 路径不带版本，多版本必须别名 |
| 构建 | `build.zig` | Cargo | `go build` | 默认约定构建，`build.klang` 可选 |

---

**一句话**：klang 是 **Zig 的显式哲学 + Rust 的错误/可选契约 + Go 的接收者可读性和模块工具链 + 统一的 interface 收口 + 全库层并发模型 + 显式绑定控制流 + 约定优先构建 + LLVM 语义降级层**，用语义冻结和路线纪律换 1.0 承诺。