# klang 教程

klang 是一门底层系统编程语言，核心口号是：**显式优先，隐式付费**。类型写出来、错误写出来、分配写出来、清理写出来、接口构造写出来。

本教程采用 Runoob（菜鸟教程）的体例：每章先讲概念和语法，再给出完整**实例**，最后给出**输出结果为**。所有带输出结果的实例都可以直接放进 `main.klang` 用 `klang run` 运行。

> 版本说明：本教程依据 `docs/spec-v1.1.md`（规范内容版本 v0.1）与当前编译器 `klang 0.1.0-dev` 编写。规范已定稿但编译器还在实现中的功能，会在对应位置标注「（实现中）」。

## 目录

1. [klang 简介](#1-klang-简介)
2. [安装与第一个程序](#2-安装与第一个程序)
3. [klang 基础语法](#3-klang-基础语法)
4. [klang 变量与常量](#4-klang-变量与常量)
5. [klang 数据类型](#5-klang-数据类型)
6. [klang 运算符](#6-klang-运算符)
7. [klang 条件语句](#7-klang-条件语句)
8. [klang 循环](#8-klang-循环)
9. [klang 函数](#9-klang-函数)
10. [klang 结构体](#10-klang-结构体)
11. [klang 数组、切片与字符串](#11-klang-数组切片与字符串)
12. [klang 指针](#12-klang-指针)
13. [klang 错误处理](#13-klang-错误处理)
14. [泛型和接口](#14-泛型和接口)
    - [OOP：用接口实现面向对象编程（struct 只装数据、方法外置、组合、动态/静态分发）](#oop用接口实现面向对象编程)
15. [klang comptime 编译期计算](#15-klang-comptime-编译期计算)
16. [klang 内存与分配器](#16-klang-内存与分配器)
17. [klang 类型转换](#17-klang-类型转换)
18. [klang 标准库常用模块](#18-klang-标准库常用模块)
19. [klang 并发](#19-klang-并发)
20. [klang 模块与 import](#20-klang-模块与-import)
21. [klang 构建与工具链](#21-klang-构建与工具链)
22. [新手常见错误清单](#22-新手常见错误清单)
23. [klang 与 Go 的对比](#23-klang-与-go-的对比)
24. [练习与下一步](#24-练习与下一步)
25. [附录：规范与实现状态](#25-附录规范与实现状态)

---

## 1. klang 简介

klang 是一门静态类型、编译到原生代码的系统编程语言。它没有类、没有继承、没有隐式类型转换、没有隐式堆分配，也没有 `try`/`?` 这类隐式错误传播语法。

### klang 的特点

- **显式类型**：`var` / `const`、函数参数、返回值、`for` 绑定都必须写明类型，编译器不做类型推断。
- **无分号**：语句用换行分隔，写 `;` 会直接报语法错误。
- **显式错误**：错误集、`Result(T, E)`、`Optional(T)` 都要用 `switch` 显式拆包。
- **显式内存**：需要堆内存时传入 `std.mem.Allocator`，离开作用域用 `defer` 显式释放。
- **值语义结构体**：结构体赋值、传参、返回都会复制一份值。
- **编译期泛型**：`comptime` 类型参数与 `where` 接口约束，编译期单态化，没有运行时类型对象。
- **显式接口构造**：动态接口值必须写 `Interface.from(T, value)`，不存在隐式转换。

### klang 与 Go 的初步印象

| 对比项 | Go | klang |
|---|---|---|
| 语句分隔 | 换行或分号 | 只用换行，禁止分号 |
| 类型声明 | `var x int = 1`，可推断 | `var x: i32 = 1`，必须显式写 |
| 结构体定义 | `type T struct { ... }` | `const T = struct { ... }` |
| 错误处理 | `error` + `if err != nil` | `error{...}` + `Result(T, E)` + `switch` |
| 接口 | 隐式实现 | `where` 静态约束 + `Interface.from` 显式构造动态值 |
| 泛型 | 类型参数方括号 | `comptime T: type` + 单态化 |
| 并发 | goroutine + channel | 标准库线程/任务/协程/通道，没有专用关键字 |
| 堆分配 | 隐式，靠 GC | 显式 `Allocator`，无 GC |

---

## 2. 安装与第一个程序

### 项目目录

一个最小的 klang 项目包含两个文件：

```text
myapp/
  klang.mod     # 项目清单：模块路径与版本
  main.klang    # 程序入口
```

`klang.mod` 内容：

```text
module example.com/hello
version v0.1.0
```

### 第一个程序

把下面的代码保存为 `main.klang`：

```klang
fn main() Result(struct {}, ProcessError) {
    std.io.println("Hello, klang!")
    return .{ .ok = .{} }
}
```

输出结果为：

```text
Hello, klang!
```

逐行说明：

- `fn main() Result(struct {}, ProcessError)`：可执行项目的**唯一合法入口签名**。没有参数，返回 `Result`，成功载荷是空结构体 `struct {}`，失败类型是内置的 `ProcessError`。
- `std.io.println("Hello, klang!")`：调用标准库打印一行。
- `return .{ .ok = .{} }`：显式返回成功。klang 没有“函数末尾自动成功返回”的魔法，`main` 的每条路径都要显式返回。
- 每行末尾没有分号。

### 运行命令

在项目目录下执行：

```bash
klang run                                  # 构建并运行
klang build                                # 只构建，产物在 .klang/out/
klang test                                 # 运行测试块
klang fmt                                  # 格式化代码
klang build -Doptimize=ReleaseFast         # 选择优化级别
klang build -Dtarget=aarch64-linux         # 交叉构建
```

> 注意：`main` 写成 `fn main() struct {}`、`fn main() i32`、带参数或裸 `return` 都会编译报错。

---

## 3. klang 基础语法

### 注释

注释从 `//` 开始到行尾结束，没有多行注释语法。

```klang
// 这是一行注释
const x: i32 = 1 // 行尾也可以写注释
```

### 语句分隔

klang 用换行分隔语句，**不允许写分号**。写 `;` 会报：

```text
error: semicolons are not allowed in klang
```

二元运算符或后缀运算符必须和左边的操作数写在同一行；太长时用括号包起来：

```klang
const total: i32 = a +
    b                       // 错误：加号和左侧不在同一行

const total2: i32 = (a
    + b)                    // 可以：括号内部允许换行
```

### 标识符与关键字

标识符只能由 ASCII 字母、数字、下划线组成，且不能以数字开头。

保留字：

`fn`、`const`、`var`、`return`、`if`、`else`、`while`、`defer`、`true`、`false`、`struct`、`error`、`switch`、`for`、`as`、`break`、`continue`、`interface`、`comptime`、`where`、`pub`、`import`、`extern`、`enum`、`union`、`thread_local`。

### 字面量

实例：

```klang
fn main() Result(struct {}, ProcessError) {
    const dec: i32 = 42
    const hex: u32 = 0xFF
    const bin: u32 = 0b1010_0101
    const flt: f64 = 3.14
    const text: []const u8 = "hello klang"
    const yes: bool = true

    std.io.println(dec)
    std.io.println(hex)
    std.io.println(bin)
    std.io.println(flt)
    std.io.println(text)
    std.io.println(yes)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
42
255
165
3.140000
hello klang
true
```

说明：

- 整数支持十进制、`0x` 十六进制、`0b` 二进制和下划线分隔。
- 浮点数必须带小数点，也可以写指数形式。
- 字符串转义支持 `\n`、`\t`、`\r`、`\"`、`\\`、`\0`。
- 字符串字面量类型是 `[]const u8`。
- 没有期望类型的整数字面量默认是 `i64`，浮点字面量默认是 `f64`。

---

## 4. klang 变量与常量

### 声明语法

```klang
var name: Type = value       // 变量：可以重新赋值
const name: Type = value     // 常量：不能重新赋值
```

`var` 和 `const` **必须写明类型**，省略类型会报：

```text
error: variable declaration 'x' requires an explicit type annotation
```

类型声明不是变量，不写 `: type`：

```klang
const Point = struct { x: i32, y: i32 }
```

### 实例

```klang
fn main() Result(struct {}, ProcessError) {
    const answer: i32 = 42
    var counter: i32 = 0
    counter = counter + 1
    counter += 2

    std.io.println(answer)
    std.io.println(counter)

    var x: i32 = 1
    {
        x = 2
    }
    std.io.println(x)

    var buf: [4]u8 = undefined
    buf[0] = 65
    std.io.println(buf[0])
    return .{ .ok = .{} }
}
```

输出结果为：

```text
42
3
2
65
```

### 作用域：不许遮蔽外层变量

- 块、`if`/`else`、`while`、`for` 体、`switch` 捕获分支、闭包体都是内部作用域。
- 内部作用域禁止声明与任何外层作用域同名的变量，报 `redeclaration of '...' in inner scope is not allowed`。
- 对已声明的 `var` 重新赋值（包括在内部作用域赋值）是合法的。

### `undefined`：只给未初始化的 `var` 用

```klang
var buf: [4096]u8 = undefined      // 正确
// const x: i32 = undefined        // 错误
```

- `undefined` 只能出现在 `var name: T = undefined` 里。
- 读取未初始化变量会报 `use of uninitialized variable '...'`。
- 分支按路径敏感检查：所有能到达读取点的路径都赋值后，才可以读取。

---

## 5. klang 数据类型

### 基础类型

| 类别 | 类型 |
|---|---|
| 有符号整数 | `i8` `i16` `i32` `i64` `i128` |
| 无符号整数 | `u8` `u16` `u32` `u64` `u128` |
| 浮点数 | `f16` `f32` `f64` `f128` |
| 布尔 | `bool`（只有 `true` / `false`） |
| 平台无关大小 | `usize` 固定等于 `u64`，`isize` 固定等于 `i64` |

klang **没有 `void`**。所有“没有返回值 / 没有载荷”的场景统一用空结构体 `struct {}` 和它的唯一值 `.{}` 表示。

### 复合类型速览

```klang
struct {}          // 空结构体，唯一值写 .{}
[N]T               // 长度为 N 的数组，如 [4]i32
[]T []const T      // 可变切片 / 只读切片
*T *const T        // 可变指针 / 只读指针
(T1, T2)           // 元组
fn(T1, T2) R       // 函数类型
error{A, B}        // 错误集
enum { red, green }            // 枚举
union { a: i32, b: f32 }       // 无标签联合
union(enum) { none, some: i32 } // 带标签联合
```

### 实例

```klang
fn main() Result(struct {}, ProcessError) {
    const small: u8 = 200
    const big: i64 = -123456789
    const ratio: f64 = 2.5
    const flag: bool = true
    const empty: struct {} = .{}
    const name: []const u8 = "klang"
    const nums: [3]i32 = .{ 1, 2, 3 }
    const view: []const i32 = nums[0..]
    const pair: (i32, []const u8) = (1, "one")

    std.io.println(small)
    std.io.println(big)
    std.io.println(ratio)
    std.io.println(flag)
    std.io.println(name)
    std.io.println(nums)
    std.io.println(view.len)
    std.io.println(pair)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
200
-123456789
2.500000
true
klang
[1, 2, 3]
3
(1, "one")
```

说明：空结构体 `struct {}` 用作“没有载荷”的返回值，但当前 `std.io.println` 不接受 `struct {}` 参数，别直接打印它。

记住两件事：**数组是 `[N]T`，不是 `[T; N]`**；**没有 `void`，空的东西写 `struct {}` 和 `.{}`**。

### enum 与 union

枚举、无标签联合和带标签联合都可以用顶层 `const` 声明，用法与 Zig 类似：

```klang
const Color = enum { red, green, blue }
const Small = enum(u8) { a = 1, b = 5 }
const U = union { i: i32, f: f64 }
const Shape = union(enum) { none, circle: f64 }

fn main() Result(struct {}, ProcessError) {
    const c: Color = Color.green
    const d: Color = .blue
    std.io.println(c)              // 输出 Color.green
    std.io.println(c == .green)    // true
    std.io.println(c.toInt())      // 1
    switch (c) {
        .red => std.io.println("R"),
        .green => std.io.println("G"),
        .blue => std.io.println("B"),
    }

    var u: U = U{ .i = 42 }
    std.io.println(u.i)            // 42
    u.f = 1.5
    std.io.println(u.f)            // 1.500000

    var s: Shape = Shape{ .circle = 2.5 }
    switch (s) {
        .none => std.io.println("none"),
        .circle as r => std.io.println(r),
    }
    return .{ .ok = .{} }
}
```

要点：
- `enum` 默认底层类型是 `u32`，可写 `enum(u8)` 指定；支持 `==`/`!=`、`switch` 穷尽匹配、`v.toInt()` 与 `EnumName.fromInt(x)`。
- 无标签 `union` 的字段共享同一块存储，字面量一次只初始化一个字段，不能 `switch` 或比较。
- `union(enum)` 自带标签，**必须**用 `switch`（或 `else`）穷尽匹配；读取 `u.field` 会检查当前标签，不匹配时运行期输出 `panic: invalid union field access` 并 abort；载荷变体可用 `as v` 捕获（`as _` 忽略）。

---

## 6. klang 运算符

### 算术与比较

- 算术：`+` `-` `*` `/` `%`，支持对应复合赋值 `+=` `-=` `*=` `/=` `%=`
- 比较：`==` `!=` `<` `<=` `>` `>=`
- 逻辑：`&&` `||`（短路）、`!`

整数除法向零截断；不同类型之间不会隐式转换。

### 位运算与移位

支持按位与 `&`、按位或 `|`、按位异或 `^`、按位取反 `~`、左移 `<<`、右移 `>>` 及复合赋值 `&=` `|=` `^=` `<<=` `>>=`，只适用于整数类型；移位量必须在 `[0, 位宽)` 内，越界运行时输出 `panic: shift amount out of range` 并 abort。

```klang
const a: u32 = 0b1010
const b: u32 = 0b0110
const andv: u32 = a & b
const left: u32 = a << 1
```

### 优先级（从高到低）

| 优先级 | 运算符 | 说明 |
|---|---|---|
| 1 | `()` `[]` `.` 调用 | 括号、索引、字段、函数调用 |
| 2 | `-` `!` `~` `&` `*`（一元） | 取负、逻辑非、按位取反、取地址、解引用 |
| 3 | `*` `/` `%` | 乘、除、取余 |
| 4 | `+` `-` | 加、减 |
| 5 | `<<` `>>` | 左移、右移 |
| 6 | `&` | 按位与 |
| 7 | `^` | 按位异或 |
| 8 | `\|` | 按位或 |
| 9 | `<` `<=` `>` `>=` | 大小比较 |
| 10 | `==` `!=` | 相等比较 |
| 11 | `&&` | 逻辑与（短路） |
| 12 | `\|\|` | 逻辑或（短路） |

### 实例

```klang
fn main() Result(struct {}, ProcessError) {
    const a: i32 = 7
    const b: i32 = 3
    std.io.println(a + b)
    std.io.println(a - b)
    std.io.println(a * b)
    std.io.println(a / b)
    std.io.println(a % b)
    std.io.println(a > b)
    std.io.println(a == 7 && b < 5)
    std.io.println(a < 0 || b == 3)
    std.io.println(!(a == b))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
10
4
21
2
1
true
true
true
true
```

---

## 7. klang 条件语句

### if / else if / else

条件必须是 `bool`，分支体用花括号包起来。`if` **只能作语句**，不能出现在变量初始化、赋值右值、函数实参、`return` 表达式、运算操作数、数组/结构体/元组字面量等需要值的位置，否则报 `if is a statement and cannot be used as an expression`。需要按条件得到值时，在分支中给显式类型变量赋值，或使用 `switch` 表达式。

```klang
if (condition) {
    // ...
} else if (other) {
    // ...
} else {
    // ...
}
```

### switch

`switch` 既可以当语句，也可以当表达式：

- 整数分支支持字面量和闭区间 `a...b`（三个点，包含两端），必须有 `else`，分支不能重复或重叠。
- 可以匹配错误标签、`Result` 的 `.ok`/`.err`、`Optional` 的 `.some`/`.none`，必须穷尽或写 `else`。
- 用 `as name` 捕获载荷，写作 `.ok as v => ...`；`as _` 表示忽略载荷且不绑定名字。
- 作表达式时所有非 `return` 分支类型一致。

### 实例：if 与整数 switch

```klang
fn main() Result(struct {}, ProcessError) {
    const score: i32 = 85
    if (score >= 90) {
        std.io.println("优秀")
    } else if (score >= 60) {
        std.io.println("及格")
    } else {
        std.io.println("不及格")
    }

    const n: i32 = 5
    const name: []const u8 = switch (n) {
        1...3 => "small",
        4...6 => "medium",
        else => "large",
    }
    std.io.println(name)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
及格
medium
```

### 实例：switch 匹配 Result 与 Optional

```klang
const ParseError = error{Empty, InvalidChar}

fn parse(text: []const u8) Result(i32, ParseError) {
    if (text.len == 0) {
        return .{ .err = .Empty }
    }
    return .{ .ok = 42 }
}

fn main() Result(struct {}, ProcessError) {
    switch (parse("ok")) {
        .ok as v => std.io.println(v),
        .err as e => std.io.println(e),
    }
    switch (parse("")) {
        .ok as v => std.io.println(v),
        .err as e => std.io.println(e),
    }
    const maybe: Optional(i32) = .{ .some = 7 }
    switch (maybe) {
        .some as v => std.io.println(v),
        .none => std.io.println("none"),
    }
    return .{ .ok = .{} }
}
```

输出结果为：

```text
42
Empty
7
```

---

## 8. klang 循环

### while

`while (条件)` 在条件为 `true` 时重复执行循环体。`break` 跳出循环，`continue` 进入下一次迭代：

```klang
var i: usize = 0
while (i < 3) {
    i += 1
}
```

### for

规范 v0.1 的 `for` 只支持**内建迭代源**：

- 数组 `[N]T`
- 切片 `[]T` / `[]const T`
- 字符串 / 字节切片 `[]const u8`
- 整数范围 `a..b`（左闭右开）

语法：

```klang
for iterable as item: T {
    // ...
}

for iterable as item: T, idx: usize {
    // ...
}
```

规则：

- 元素绑定必须写类型；索引绑定（如果写了）必须写 `usize`。
- **`for` 绑定不允许写 `_`**。
- 索引从 0 开始，由编译器独立计数。
- 如果写成 `a..b` 且 `a >= b`，循环体一次都不执行。
- 只支持内建迭代源：数组 `[N]T`、切片 `[]T`/`[]const T`、字符串/字节切片、整数范围 `a..b`。不调用用户自定义的 `iterate()` / `next()`，也不识别接口值或 `std.iter` 迭代器；对非内建源使用 `for` 报 `type '<T>' is not a builtin iterable`。
- 自定义迭代或 `std.iter` 组合子结果请使用 `while` 显式循环消费元素（`std.iter` 迭代器用 `next()` 返回 `Optional(T)`，见第 18 章）。

### 实例

```klang
fn main() Result(struct {}, ProcessError) {
    var i: usize = 0
    while (i < 4) {
        i += 1
        if (i == 2) {
            continue
        }
        if (i == 4) {
            break
        }
        std.io.println(i)
    }

    const xs: [3]i32 = .{ 10, 20, 30 }
    for xs as x: i32 {
        std.io.println(x)
    }
    for xs as x: i32, idx: usize {
        std.io.println(idx)
        std.io.println(x)
    }
    const n: usize = 3
    for 0..n as k: usize {
        std.io.println(k)
    }
    return .{ .ok = .{} }
}
```

输出结果为：

```text
1
3
10
20
30
0
10
1
20
2
30
0
1
2
```

---

## 9. klang 函数

### 函数定义

```klang
fn name(param: Type, ...) ReturnType {
    // ...
}
```

- 参数和返回值类型都必须显式写。
- 返回非 `struct {}` 类型的函数，必须在所有可能继续的路径上显式 `return`，否则报 `missing return in function '...'`。
- 返回 `struct {}` 的函数可以执行到函数体末尾，隐式返回 `.{}`。
- 支持递归和先调用后定义（同一模块内）。

### 实例：函数、递归与闭包

```klang
fn add(a: i32, b: i32) i32 {
    return a + b
}

fn fact(n: i32) i32 {
    if (n <= 1) {
        return 1
    }
    return n * fact(n - 1)
}

fn log(msg: []const u8) struct {} {
    std.io.println(msg)
}

fn makeAdder(base: i32) fn(i32) i32 {
    return fn(x: i32) i32 {
        return x + base
    }
}

fn main() Result(struct {}, ProcessError) {
    log("start")
    std.io.println(add(2, 3))
    std.io.println(fact(5))
    const add10: fn(i32) i32 = makeAdder(10)
    std.io.println(add10(5))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
start
5
120
15
```

说明：

- 函数类型写作 `fn(T1, T2) R`。
- 具名函数、非捕获函数字面量、捕获函数字面量都可以作为函数值。
- 闭包按**引用**捕获外层局部变量；捕获可变变量后，闭包里赋值会写回外层；捕获不可变变量后赋值会报 `cannot assign to captured constant`。

---

## 10. klang 结构体

Go 语言中数组只能存储同一类型的数据；在结构体中，我们可以为不同项定义不同的数据类型。结构体是由一系列具有相同类型或不同类型的数据构成的数据集合。

结构体表示一项记录，比如保存图书馆的书籍记录，每本书有以下属性：

- `title`：标题
- `author`：作者
- `subject`：学科
- `book_id`：书籍 ID

### 定义结构体

klang 用 `const 名字 = struct { ... }` 定义结构体，字段必须写明类型：

```klang
const Book = struct {
    title: []const u8,
    author: []const u8,
    subject: []const u8,
    book_id: i32,
}
```

和 Go 不同，klang 没有 `type Books struct` 这种写法，也没有零值自动填充：结构体字面量必须写全所有字段。

#### 实例：定义并创建结构体

```klang
const Book = struct {
    title: []const u8,
    author: []const u8,
    subject: []const u8,
    book_id: i32,
}

fn main() Result(struct {}, ProcessError) {
    const book1: Book = Book{
        .title = "klang 语言",
        .author = "klang.dev",
        .subject = "klang 语言教程",
        .book_id = 6495407,
    }
    const book2: Book = .{
        .title = "Go 语言",
        .author = "runoob.com",
        .subject = "Go 语言教程",
        .book_id = 6495700,
    }
    std.io.println(book1)
    std.io.println(book2)
    std.io.println(book1.title)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
Book{ .title = "klang 语言", .author = "klang.dev", .subject = "klang 语言教程", .book_id = 6495407 }
Book{ .title = "Go 语言", .author = "runoob.com", .subject = "Go 语言教程", .book_id = 6495700 }
klang 语言
```

要点：

- 结构体字面量字段顺序随意，但必须写全、不能重复。缺字段会报 `struct 'Book' expects 4 field(s), found ...`。
- `Book{ ... }` 和 `.{ ... }` 在已知目标类型时等价。
- 结构体是**值语义**：赋值、传参、返回都会复制一份值。
- 递归结构体必须通过指针或切片间接，不能直接包含自己。

### 访问结构体成员

使用点号 `.` 访问成员，格式为 `结构体.成员名`。只有 `var` 声明的结构体才能修改字段；对 `const` 结构体字段赋值会报 `cannot assign to immutable target`。

#### 实例

```klang
const Book = struct {
    title: []const u8,
    author: []const u8,
    subject: []const u8,
    book_id: i32,
}

fn main() Result(struct {}, ProcessError) {
    var book1: Book = Book{
        .title = "",
        .author = "",
        .subject = "",
        .book_id = 0,
    }
    var book2: Book = Book{
        .title = "",
        .author = "",
        .subject = "",
        .book_id = 0,
    }

    book1.title = "klang 语言"
    book1.author = "klang.dev"
    book1.subject = "klang 语言教程"
    book1.book_id = 6495407

    book2.title = "Python 教程"
    book2.author = "runoob.com"
    book2.subject = "Python 语言教程"
    book2.book_id = 6495700

    std.io.println(book1.title)
    std.io.println(book1.author)
    std.io.println(book1.subject)
    std.io.println(book1.book_id)
    std.io.println(book2.title)
    std.io.println(book2.author)
    std.io.println(book2.subject)
    std.io.println(book2.book_id)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang 语言
klang.dev
klang 语言教程
6495407
Python 教程
runoob.com
Python 语言教程
6495700
```

也可以先声明未初始化的结构体，再逐个字段赋值：

```klang
var book: Book = undefined
book.title = "klang 语言"
book.author = "klang.dev"
book.subject = "klang 语言教程"
book.book_id = 6495407
```

### 结构体作为函数参数

你可以像其他数据类型一样把结构体作为参数传给函数。klang 的结构体参数是**值传递**：函数拿到的是副本，修改副本不会影响原来的变量。需要修改原变量时，传指针 `*Book`。

#### 实例

```klang
const Book = struct {
    title: []const u8,
    author: []const u8,
    subject: []const u8,
    book_id: i32,
}

fn printBook(book: Book) struct {} {
    std.io.println(book.title)
    std.io.println(book.author)
    std.io.println(book.subject)
    std.io.println(book.book_id)
}

fn main() Result(struct {}, ProcessError) {
    const book1: Book = Book{
        .title = "klang 语言",
        .author = "klang.dev",
        .subject = "klang 语言教程",
        .book_id = 6495407,
    }
    printBook(book1)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang 语言
klang.dev
klang 语言教程
6495407
```

### 结构体指针

结构体指针的写法和其他指针一样：声明一个 `*Book` 类型的变量，再用 `&` 指向结构体变量：

```klang
var ptr: *Book = &book1
```

如果只需要读取，通常写只读指针 `const ptr: *const Book = &book1`。

通过结构体指针访问成员仍然使用 `.`，klang 会自动解引用：

```klang
ptr.title
```

#### 实例：通过指针修改结构体

```klang
const Book = struct {
    title: []const u8,
    author: []const u8,
    subject: []const u8,
    book_id: i32,
}

fn rename(book: *Book, title: []const u8) struct {} {
    book.title = title
}

fn main() Result(struct {}, ProcessError) {
    var book1: Book = Book{
        .title = "klang 语言",
        .author = "klang.dev",
        .subject = "klang 语言教程",
        .book_id = 6495407,
    }
    rename(&book1, "klang 新标题")
    std.io.println(book1.title)

    const ptr: *Book = &book1
    std.io.println(ptr.title)
    std.io.println(ptr.author)
    std.io.println(ptr.book_id)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang 新标题
klang 新标题
klang.dev
6495407
```

说明：

- `*Book` 可读写，`*const Book` 只读。
- `ptr.field` 自动解引用，不需要写 `(*ptr).field`。
- 不能对临时值取地址，只能对左值取地址。

### 结构体方法

klang 没有类、没有 `impl` 块、没有方法重载。方法只是“第一个参数是接收者的普通函数”：

```klang
fn (self: *Counter) inc() struct {} {
    self.value += 1
}
```

它完全等价于：

```klang
fn inc(self: *Counter) struct {} {
    self.value += 1
}
```

调用 `c.inc()` 时，如果接收者 `self` 是 `*T` 且 `c` 是可变左值，编译器自动取地址；如果接收者是值类型而调用者是指针，编译器自动解引用。

#### 实例：结构体方法

```klang
const Counter = struct {
    value: i32,
}

fn (self: *Counter) inc() struct {} {
    self.value += 1
}

fn (self: Counter) get() i32 {
    return self.value
}

fn main() Result(struct {}, ProcessError) {
    var c: Counter = Counter{ .value = 0 }
    c.inc()
    c.inc()
    std.io.println(c.get())
    std.io.println(c.value)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
2
2
```

说明：

- 任何模块都可以给任何类型写函数，没有孤儿规则。
- 接收者首参是 `*T` 用于修改字段；只需要读取时可以用值接收者 `T` 或只读指针 `*const T`。
- 静态方法写作 `fn Type.name(...)`；泛型结构体的静态方法必须带 `comptime` 参数。

### 结构体是值语义

把结构体赋给另一个变量、作为参数传入或返回，都会复制一份值。下面的例子中，修改副本不会影响原值。

#### 实例

```klang
const Point = struct {
    x: i32,
    y: i32,
}

fn movePoint(p: Point) Point {
    var q: Point = p
    q.x += 10
    return q
}

fn main() Result(struct {}, ProcessError) {
    const origin: Point = Point{ .x = 1, .y = 2 }
    const moved: Point = movePoint(origin)
    std.io.println(origin)
    std.io.println(moved)

    var copy: Point = origin
    copy.x = 99
    std.io.println(origin.x)
    std.io.println(copy.x)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
Point{ .x = 1, .y = 2 }
Point{ .x = 11, .y = 2 }
1
99
```

### 嵌套结构体

结构体字段可以是另一个结构体，通过连续的点号访问。

#### 实例

```klang
const Author = struct {
    name: []const u8,
    country: []const u8,
}

const Book = struct {
    title: []const u8,
    author: Author,
    price: f64,
}

fn main() Result(struct {}, ProcessError) {
    var b: Book = Book{
        .title = "klang 语言",
        .author = Author{ .name = "klang.dev", .country = "中国" },
        .price = 39.5,
    }
    std.io.println(b.author.name)
    b.author.name = "klang 团队"
    std.io.println(b.author.name)
    std.io.println(b)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang.dev
klang 团队
Book{ .title = "klang 语言", .author = Author{ .name = "klang 团队", .country = "中国" }, .price = 39.500000 }
```

### 结构体数组

多个结构体可以放进固定长度数组，再用 `for` 遍历。

#### 实例

```klang
const Point = struct {
    x: i32,
    y: i32,
}

fn main() Result(struct {}, ProcessError) {
    const points: [2]Point = .{
        Point{ .x = 1, .y = 2 },
        Point{ .x = 3, .y = 4 },
    }
    for points as p: Point {
        std.io.println(p)
    }
    return .{ .ok = .{} }
}
```

输出结果为：

```text
Point{ .x = 1, .y = 2 }
Point{ .x = 3, .y = 4 }
```

### 泛型结构体

`struct(comptime T: type)` 可以声明类型参数，编译期按具体类型单态化：

```klang
const Box = struct(comptime T: type) {
    value: T,
}
```

#### 实例

```klang
const Box = struct(comptime T: type) {
    value: T,
}

fn main() Result(struct {}, ProcessError) {
    const a: Box(i32) = Box(i32){ .value = 7 }
    const b: Box([]const u8) = Box{ .value = "klang" }
    std.io.println(a.value)
    std.io.println(b.value)
    std.io.println(a.value + 1)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
7
klang
8
```

说明：泛型结构体字面量可以写 `Box(i32){ ... }`，也可以省略类型实参写成 `Box{ ... }` 由字段值推断；推断不出来会报错。

### 字段可见性 pub（进阶）

同一模块内 `pub` 字段跨文件可访问，非 `pub` 字段只在定义文件内可访问：

```klang
// model.klang
pub const User = struct {
    pub name: []const u8,
    password_hash: u64,
}
```

其他文件可以直接读写 `user.name`，但访问 `user.password_hash` 会报：

```text
error: field 'password_hash' of struct 'User' is private to its file
```

### klang 结构体与 Go 结构体对比

| 对比项 | Go | klang |
|---|---|---|
| 定义语法 | `type Books struct { ... }` | `const Book = struct { ... }` |
| 字段类型 | 可省略（同类型字段写在一起） | 每个字段必须写 `: 类型` |
| 字面量 | 支持位置字面量 `Books{"a", 1}` 与字段字面量 | 只支持字段字面量 `Book{ .title = "a", .id = 1 }` |
| 省略字段 | 省略字段取零值 | 必须写全，或 `var b: Book = undefined` 后逐字段赋值 |
| 值语义 | 值类型，传参复制 | 值类型，传参、赋值、返回都复制 |
| 修改原值 | 传 `&book` 指针 | 传 `*Book` 指针，`ptr.field` 自动解引用 |
| 方法 | `func (b Books) Method()` | `fn (self: *Book) method() struct {}`，与普通函数首参等价 |
| 继承/嵌入 | 支持结构体嵌入 | 不支持嵌入，用嵌套字段组合 |
| 字段可见性 | 首字母大小写 | `pub` 修饰符 |
| 零值 | 自动零值 | 无自动零值，未初始化必须写 `undefined` 或完整字面量 |

---

## 11. klang 数组、切片与字符串

### 数组

- `[N]T` 是固定长度数组，`N` 必须是编译期常量。
- 初始化用 `.{ e1, e2, ... }`。
- `.len` 返回长度。
- `a[i]` 访问元素；越界会在运行时输出 `panic: index out of bounds` 并 abort。

### 切片

- `[]T` 是可变切片，`[]const T` 是只读切片。
- 切片本质是“指针 + 长度”的视图，不拥有元素内存。
- 用 `a[start..end]` 或 `a[start..]` 切片。
- 数组可以自动退化为切片；`[]T` 可以退化为 `[]const T`。

### 字符串

- 字符串字面量类型是 `[]const u8`，也可以按字节切片使用。
- 常用函数在 `std.string`：`eql`、`startsWith`、`endsWith`、`contains`、`indexOf`、`trim`。

### 实例

```klang
fn main() Result(struct {}, ProcessError) {
    const arr: [4]i32 = .{ 1, 2, 3, 4 }
    const s: []const i32 = arr[1..3]
    std.io.println(arr.len)
    std.io.println(s.len)
    std.io.println(s[0])
    std.io.println(s[1])
    std.io.println(arr)

    const text: []const u8 = "  klang  "
    const trimmed: []const u8 = std.string.trim(text)
    std.io.println(std.string.eql(trimmed, "klang"))
    std.io.println(std.string.startsWith(trimmed, "kl"))
    std.io.println(std.string.endsWith(trimmed, "ng"))
    std.io.println(std.string.contains(trimmed, "an"))
    const pos: Optional(usize) = std.string.indexOf(trimmed, "an")
    std.io.println(Optional.unwrapOr(pos, 0))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
4
2
2
3
[1, 2, 3, 4]
true
true
true
true
2
```

### 拥有缓冲区与 UTF-8 校验：`std.string.String` / `std.string.Text`

语言层没有 `string` 关键字，字符串字面量就是 `[]const u8`。当需要**拥有**一段可变字节、或需要**保证内容是合法 UTF-8** 时，使用 `std.string` 模块下的两个结构体类型：

- `std.string.String`：调用方拥有的可变字节缓冲区（私有字段 `bytes` / `cap` / `allocator`）。**不保证**内容是合法 UTF-8。`init(allocator, source)` / `fromBytes(allocator, source)` 复制字节并返回 `Result(String, AllocError)`；`append` 按倍增策略扩容；用完必须调用 `deinit()`。
- `std.string.Text`：保证为合法 UTF-8 的不可变视图（不拥有内存、无需 `deinit`）。`Text.from(source)` 校验字节，失败返回 `Result(Text, Utf8Error)` 的 `.err = .InvalidUtf8`。
- `std.string.CharsIterator`：`Text.chars()` 返回的**自定义**码点迭代器——既不是切片，也不是 `std.iter` 通用迭代器；用 `while` 配合 `it.next()`（返回 `Optional(u32)`）逐码点消费。

```klang
fn main() Result(struct {}, ProcessError) {
    var alloc: std.mem.Allocator = std.heap.page_allocator
    const r: Result(std.string.String, AllocError) = std.string.String.init(alloc, "héllo")
    var s: std.string.String = switch (r) {
        .ok as v => v,
        .err as _ => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "oom" } },
    }
    const app: Result(struct {}, AllocError) = s.append(" 世界")
    switch (app) {
        .ok => {},
        .err as _ => return .{ .err = .{ .tag = .Failed, .code = 3, .message = "append" } },
    }
    std.io.println(s.len())        // 字节长度：13
    std.io.println(s.capacity())   // 容量：倍增，但至少放大到新长度
    const tr: Result(std.string.Text, std.string.Utf8Error) = s.asText()
    const t: std.string.Text = switch (tr) {
        .ok as v => v,
        .err as _ => return .{ .err = .{ .tag = .Failed, .code = 2, .message = "utf8" } },
    }
    std.io.println(t.charCount())  // 码点数：8
    var it: std.string.CharsIterator = t.chars()
    while (true) {
        const n: Optional(u32) = it.next()
        switch (n) {
            .some as cp => std.io.println(cp),
            .none => { break },
        }
    }
    s.deinit()
    return .{ .ok = .{} }
}
```

输出结果为：

```text
13
13
8
104
233
108
108
111
32
19990
30028
```

---

## 12. klang 指针

- `&lvalue` 取地址，得到 `*T`（不可变左值为 `*const T`）。
- `*p` 解引用，可读可写（只读指针不能写）。
- `*T` 可隐式转成 `*const T`，反过来不行。
- 不能对临时值取地址。
- 指针到结构体可以用 `p.field` 自动解引用；指针到数组/切片/字符串也支持索引、切片、`.len`。

### 实例

```klang
fn swap(a: *i32, b: *i32) struct {} {
    const tmp: i32 = *a
    *a = *b
    *b = tmp
}

fn main() Result(struct {}, ProcessError) {
    var x: i32 = 1
    var y: i32 = 2
    swap(&x, &y)
    std.io.println(x)
    std.io.println(y)

    const p: *i32 = &x
    std.io.println(*p)
    *p = 10
    std.io.println(x)

    const cp: *const i32 = p
    std.io.println(*cp)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
2
1
2
10
10
```

---

## 13. klang 错误处理

klang 的错误模型分为三层：**编译错误**由编译器在构建阶段拒绝并输出诊断；**运行时致命错误（panic）**由运行时直接终止进程、不可恢复；**可恢复错误**使用错误集、`Result(T, E)` 与 `Optional(T)`，必须显式拆包，不会被自动推断，也不会隐式传播。可恢复错误用 `Result`，程序逻辑无法继续的致命错误用 `panic`，两者不混用。

### 错误集

```klang
const FileError = error{NotFound, PermissionDenied, Io}
const AnyFileError = FileError | error{Timeout}
```

- 错误标签字面量写作 `.NotFound`。
- 窄错误集可以赋值给包含它全部标签的宽错误集，反过来不行。
- 带详细信息的错误可以定义成带 `tag` 字段的结构体。

### Result(T, E)

构造：

- 成功：`return .{ .ok = 值 }`
- 失败：`return .{ .err = 错误 }`
- 成功载荷是空结构体：`return .{ .ok = .{} }`

拆包必须显式使用 `switch`：

```klang
const value: i32 = switch (r) {
    .ok as v => v,
    .err as e => return .{ .err = e },
}
```

klang **没有** `try`、`?`、`catch`，也没有 `errdefer`。错误要传播，就写 `switch` 加 `return .{ .err = ... }`。

常用组合子：

- `Result.isOk(r)` / `Result.isErr(r)` → `bool`
- `Result.unwrapOr(r, 默认值)`
- `Result.toOptional(r)`
- `Result.map(r, f)` / `Result.map_err(r, f)` / `Result.or_else(r, f)` / `Result.context(r, ctx)`

### Optional(T)

```klang
const maybe: Optional(i32) = .{ .some = 5 }
const empty: Optional(i32) = .{ .none }
```

同样必须用 `switch` 显式拆包。数字 0 不会自动变成 `.none`。组合子有 `Optional.unwrapOr`、`Optional.map`、`Optional.mapOr`、`Optional.isSome`、`Optional.isNone`。

### panic 与不可恢复错误

`panic(message)` 是语言内建调用，参数为字符串或字节切片，用于表达“程序逻辑已无法继续”的致命错误：

```klang
fn loadOrDie(config: []const u8) []const u8 {
    if (config.len == 0) {
        panic("config path is empty")
    }
    return config
}
```

- 显式 `panic("...")` 会向 stderr 输出 `panic: <message>`，随后调用 `abort()` 异常终止进程，退出状态非成功。
- 运行时致命检查也会走同一条 panic 路径：数组/切片越界或逆序（`panic: index out of bounds`）、移位量越界（`panic: shift amount out of range`）、整数加减乘与取负溢出（`panic: integer overflow`）、除零/取余零（`panic: division by zero`）、有符号最小整数除以或取余 `-1`（`panic: integer overflow`）、非法接口值（`panic: invalid interface value`）与非法联合字段访问（`panic: invalid union field access`）。
- panic 不可恢复、不可捕获，也不会执行 `defer`；不要在可恢复场景（例如文件打不开、用户输入解析失败）使用 panic，这类错误应返回 `Result(T, E)` 并由调用方 `switch` 传播。

整数运算示例：

```klang
fn main() Result(struct {}, ProcessError) {
    const a: u8 = 250
    const b: u8 = 10
    std.io.println(a + b) // 运行期 panic: integer overflow
    return .{ .ok = .{} }
}
```

### 三层断言：unreachable、std.assert 与 std.testing

klang 把“这里必须成立”的断言分成三层，归属和失败行为都不同，不要混成一个 `assert`：

| 层 | 归属 | 写法 | 失败行为 | 使用场景 |
|---|---|---|---|---|
| 1. 不可达断言 | 语言内建 | `unreachable` | 触发 panic 并终止 | 编译器或人可证明走不到的控制流 |
| 2. 运行时断言 | 标准库 | `std.assert(cond, msg)` | 触发 panic 并终止 | 不变量检查、参数前置条件 |
| 3. 测试断言 | 测试框架标准库 | `std.testing.expectEq(a, b)` 等 | 返回 `Result(struct {}, TestError)`，不 panic | 测试流程中记录失败并汇总 |

`unreachable` 是独立语句，也可作为 `switch` 分支体：

```klang
fn pick(n: i32) i32 {
    const v: i32 = switch (n) {
        0 => 10,
        else => unreachable,
    }
    if (n < 0) {
        unreachable
    }
    return v
}
```

执行到 `unreachable` 会向 stderr 输出 `panic: reached unreachable` 并 abort，不执行 `defer`。

`std.assert(cond, msg)` 在 `cond` 为 `false` 时 panic，消息支持字符串字面量或 `[]const u8` 切片：

```klang
fn divide(a: i32, b: i32) i32 {
    std.assert(b != 0, "divisor must not be zero")
    return a / b
}
```

`std.testing.expectEq(a, b)` 返回 `Result(struct {}, TestError)`，失败只返回 `.err = .ExpectFailed`，不终止进程，适合在测试代码里显式检查并汇总。`TestError = error{ExpectFailed, UnexpectedError}`，除 `expectEq` 外还提供 `expectNe`、`expectTrue`/`expectFalse`、`expectOk`/`expectErr`、`expectSome`/`expectNone`、`all` 组合子与 `unwrapOk`；`expectEq`/`expectNe` 支持基础类型、错误集、字符串与字节切片、切片、数组、结构体、`union(enum)`、`Result` 与 `Optional` 的结构化等价比较（`Result` 只比较标签与活跃载荷）：

```klang
fn main() Result(struct {}, ProcessError) {
    const r: Result(struct {}, TestError) = std.testing.expectEq(2 + 2, 4)
    switch (r) {
        .ok => std.io.println("passed"),
        .err as e => std.io.println(e),
    }
    return .{ .ok = .{} }
}
```

输出结果为：

```text
passed
```

### 测试块与 `klang test`

`test` 是关键字，顶层 `test "<名称>" { ... }` 声明一个测试（无宏、无属性），可选参数 `(t: *std.testing.T)` 用于收集全部失败。`test` 块内可访问同文件 `pub` 与非 `pub` 声明；独立测试文件遵守普通 import 规则：

```klang
// util.klang
pub fn add(a: i32, b: i32) i32 {
    return a + b
}

test "add works" {
    return std.testing.expectEq(add(1, 2), 3)
}

test "collect failures" (t: *std.testing.T) {
    t.expectEq(add(2, 2), 4)
    t.expectTrue(add(0, 0) == 0)
}
```

无参测试块返回 `struct {}` 或 `Result(struct {}, TestError)`，`return;` 等价 `return .{}`；带 `t` 参数时返回 `struct {}`，运行器在测试结束后检查 `t.failed` 并打印所有 `failures`（`  at <file>:<line>:<col>` 与 `    <message>`）。多断言可用 `std.testing.all(.{ ... })` 按从左到右求值遇首个失败短路。`Result` 解包用显式 `switch` 或 `std.testing.unwrapOk(r)`，没有 `try`/`?`。

`klang test` 自动发现 `*_test.klang`、`test/` 下的 `.klang` 以及任意源码内嵌的 `test` 块，按相对路径排序后顺序运行；`klang build` 忽略测试块与测试文件。常用选项：

```bash
klang test                         # 运行全部测试
klang test --filter "parse"        # 只运行名字包含 parse 的测试
klang test --run "parse valid"     # 运行精确名字的测试
klang test --list                  # 列出所有测试，不运行
klang test --verbose               # 打印每个测试的开始行
```

输出格式为 `running N tests`、每个测试 `test "<name>" ... ok` 或 `FAILED`、末尾 `P passed, F failed`；有失败时 stderr 输出 `error: Failed` 且退出码为 1，过滤后没有测试时输出 `no tests found` 且退出码为 0。测试内 `panic` 不被运行器捕获，会直接终止进程。

### 实例：Result 与 Optional

```klang
const ParseError = error{Empty, InvalidChar}

fn parse(text: []const u8) Result(i32, ParseError) {
    if (text.len == 0) {
        return .{ .err = .Empty }
    }
    return .{ .ok = 42 }
}

fn main() Result(struct {}, ProcessError) {
    const r: Result(i32, ParseError) = parse("klang")
    const value: i32 = switch (r) {
        .ok as v => v,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "parse failed" } },
    }
    std.io.println(value)
    std.io.println(Result.isOk(r))
    std.io.println(Result.unwrapOr(r, 0))

    const opt: Optional(i32) = Result.toOptional(r)
    std.io.println(Optional.unwrapOr(opt, 0))

    const none: Optional(i32) = .{ .none }
    std.io.println(Optional.isNone(none))
    std.io.println(Optional.mapOr(none, 100, fn(v: i32) i32 { return v * 2 }))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
42
true
42
42
true
100
```

### main 与内置 ProcessError

可执行项目的入口只有一种合法签名：

```klang
fn main() Result(struct {}, ProcessError) {
    return .{ .ok = .{} }
}
```

`ProcessError` 是内置固定结构：

```klang
struct {
    tag: error{Usage, NotFound, Io, Failed},
    code: u8,
    message: []const u8,
}
```

- 成功写 `return .{ .ok = .{} }`，进程退出码为 0。
- 失败写 `return .{ .err = .{ .tag = .NotFound, .code = 2, .message = "file not found" } }`。
- 返回 `.err` 时，运行时把 stdout 刷新并重定向到 stderr，输出 `error: <Tag>: <message>`，以 `code` 退出（`code` 为 0 时按 1 处理）。
- 业务错误（如 `ParseError`）必须在 `main` 里显式映射为 `ProcessError`，没有隐式转换。

返回错误示例：

```klang
fn main() Result(struct {}, ProcessError) {
    return .{ .err = .{ .tag = .NotFound, .code = 2, .message = "file not found" } }
}
```

输出结果为（写入 stderr，退出码 2）：

```text
error: NotFound: file not found
```

---

## 14. 泛型和接口

本章先介绍泛型的常见写法，再介绍接口和 `where` 约束；接口负责抽象与动态分发，泛型负责类型参数化与静态分发。

### 泛型函数（类型参数）

类型参数写在 `comptime` 后面并使用 `type` 类型；调用时可以显式给出类型实参，也可以由上下文推断：

```klang
fn identity(comptime T: type, value: T) T {
    return value
}

fn main() Result(struct {}, ProcessError) {
    const a: i32 = identity(i32, 7)
    const s: []const u8 = identity([]const u8, "klang")
    std.io.println(a)
    std.io.println(s)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
7
klang
```

### 泛型函数（编译期值参数）

值参数同样可以泛型化，写 `comptime 名称: 具体类型`；它在编译期求值，可用于生成不同常量行为或数组长度：

```klang
fn addN(comptime N: i32, x: i32) i32 {
    return x + N
}

fn main() Result(struct {}, ProcessError) {
    std.io.println(addN(5, 7))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
12
```

### 泛型结构体

结构体类型声明后跟 `(comptime T: type)`，字段类型可以使用 `T`；构造字面量时写 `Box(i32){ ... }` 或省略类型实参由字段推断：

```klang
const Box = struct(comptime T: type) {
    value: T,
}

fn main() Result(struct {}, ProcessError) {
    const b: Box([]const u8) = Box([]const u8){ .value = "klang" }
    const n: Box(i32) = Box{ .value = 42 }
    std.io.println(b.value)
    std.io.println(n.value)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang
42
```

### 泛型接口与关联类型

接口也可以带泛型参数，并声明关联类型 `type Item`；实现类型通过方法返回具体类型，使用 `where T: Interface(实参)` 在编译期约束：

```klang
interface Seq(comptime T: type) {
    type Item
    fn first(self: *const Self) T
    fn item(self: *const Self) Self.Item
}

const Pair = struct {
    a: i32,
    item: i32,
}

fn (self: *const Pair) first() i32 {
    return self.a
}

fn (self: *const Pair) item() i32 {
    return self.item
}

fn main() Result(struct {}, ProcessError) {
    const p: Pair = Pair{ .a = 2, .item = 42 }
    const s: Seq(i32) = Seq(i32).from(Pair, &p)
    std.io.println(s.first())
    std.io.println(s.item())
    return .{ .ok = .{} }
}
```

输出结果为：

```text
2
42
```

泛型的完整约束写法（`where T: Interface`）见后文《where 静态约束》和 OOP 栏目中的静态分发示例。

### 接口

`interface` 只声明方法签名（和关联类型 `type Item`），不存数据，不支持继承。方法签名里的 `Self` 表示“将来实现这个接口的具体类型”。

动态接口值必须通过 `Interface.from(T, value)` **显式构造**，构造点会检查 `T` 的方法集：

```klang
interface Greeter {
    fn greet(self: *Self) []const u8
}
```

- 传 `*T` / `*const T` 时，接口共享原来的具体值。
- 传具体值 `T` 时，运行时会堆拷贝一份并由接口值持有。
- 动态调用走 vtable；接口值非法时运行期走 panic 路径，输出 `panic: invalid interface value` 并 abort。

#### 实例：接口与动态分发

```klang
interface Greeter {
    fn greet(self: *Self) []const u8
}

const Person = struct {
    name: []const u8,
}

fn (self: *Person) greet() []const u8 {
    return self.name
}

fn main() Result(struct {}, ProcessError) {
    var p: Person = Person{ .name = "klang" }
    const g: Greeter = Greeter.from(Person, &p)
    std.io.println(g.greet())
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang
```

### OOP：用接口实现面向对象编程

klang 没有 `class` 关键字，也不支持继承；OOP 由五条规则组合实现：

- **struct 只装数据**：`struct` 块里只写字段和字段类型，不写方法实现。
- **方法外置**：方法写成顶层的 `fn (self: *T) method()`，与普通函数首参等价，不放在 `struct` 内部。
- **组合代替继承**：在结构体里放另一个结构体字段来复用数据，通过字段访问或方法转发复用行为。
- **动态分发用 interface**：`interface` 只声明方法签名（和关联类型 `type Item`），不存数据、不做实现；用 `Interface.from(T, value)` 显式构造接口值，动态调用经 vtable 分发。
- **静态分发用 where 约束**：用 `where T: Interface` 泛型约束在编译期检查方法集并单态化，无 vtable。

| OOP 特性 | klang 的实现方式 |
|---|---|
| 封装 | `struct` 字段 + 方法；`pub` 控制跨文件可见性，非 `pub` 字段仅定义文件可访问 |
| 抽象 | `interface` 只写方法签名和关联类型，不能直接创建接口实例，必须 `Interface.from` |
| 多态 | 动态：接口值 + vtable；静态：`fn f(comptime T: type where T: I, x: T)` |
| 继承 | 不支持继承；用嵌套字段组合复用数据，用接口复用行为约定 |
| 重写/动态绑定 | 具体类型各自实现接口方法，调用时按运行时具体类型分派 |

#### 1. struct 只装数据

`struct` 只负责描述数据布局；下面 `User` 里只有字段，没有方法：

```klang
const User = struct {
    name: []const u8,
    age: i32,
}

fn main() Result(struct {}, ProcessError) {
    const u: User = User{ .name = "klang", .age = 3 }
    std.io.println(u.name)
    std.io.println(u.age)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang
3
```

#### 2. 方法外置

方法定义在 `struct` 外面，接收者 `self` 写在参数列表第一位；调用时用 `对象.方法()` 语法：

```klang
const Counter = struct {
    value: i64,
}

fn (self: *Counter) add(delta: i64) i64 {
    self.value += delta
    return self.value
}

fn main() Result(struct {}, ProcessError) {
    var c: Counter = Counter{ .value = 0 }
    std.io.println(c.add(3))
    std.io.println(c.add(4))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
3
7
```

`self: *Counter` 表示通过指针接收者可修改原对象；只读方法可以写值接收者。

#### 3. 组合代替继承

用嵌套字段组合复用数据，并在方法里转发调用，而不是继承父类：

```klang
const Engine = struct {
    power: i64,
}

fn (self: *Engine) showPower() i64 {
    return self.power
}

const Car = struct {
    engine: Engine,
    seats: i64,
}

fn (self: *Car) total() i64 {
    return self.engine.showPower() + self.seats
}

fn main() Result(struct {}, ProcessError) {
    var car: Car = Car{ .engine = Engine{ .power = 100 }, .seats = 5 }
    std.io.println(car.total())
    return .{ .ok = .{} }
}
```

输出结果为：

```text
105
```

#### 4. 动态分发：用 interface 接口值

接口值在运行期保存具体类型指针和 vtable，调用哪个实现由运行时具体类型决定：

```klang
interface Shape {
    fn label(self: *Self) []const u8
    fn area(self: *Self) i64
}

const Rect = struct {
    width: i64,
    height: i64,
}

fn (self: *Rect) label() []const u8 {
    return "rect"
}

fn (self: *Rect) area() i64 {
    return self.width * self.height
}

const Square = struct {
    side: i64,
}

fn (self: *Square) label() []const u8 {
    return "square"
}

fn (self: *Square) area() i64 {
    return self.side * self.side
}

fn main() Result(struct {}, ProcessError) {
    var rect: Rect = Rect{ .width = 3, .height = 4 }
    var square: Square = Square{ .side = 5 }
    const s1: Shape = Shape.from(Rect, &rect)
    const s2: Shape = Shape.from(Square, &square)
    std.io.println(s1.label())
    std.io.println(s1.area())
    std.io.println(s2.label())
    std.io.println(s2.area())
    return .{ .ok = .{} }
}
```

输出结果为：

```text
rect
12
square
25
```

#### 5. 静态分发：用 where 约束

`where T: Interface` 在编译期检查类型是否实现接口，并直接单态化调用，不产生 vtable：

```klang
interface Valued {
    fn value(self: Self) i64
}

const Box = struct {
    n: i64,
}

fn (self: Box) value() i64 {
    return self.n
}

fn valueOf(comptime T: type where T: Valued, item: T) i64 {
    return item.value()
}

fn main() Result(struct {}, ProcessError) {
    const b: Box = Box{ .n = 42 }
    std.io.println(valueOf(Box, b))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
42
```

`where` 的约束检查发生在编译期；满足约束的具体类型只生成对应的单态化函数。

#### 两种分发方式对比

| 对比项 | 动态分发 | 静态分发 |
|---|---|---|
| 语法 | `const s: Shape = Shape.from(T, value)` | `fn f(comptime T: type where T: I, x: T)` |
| 实现 | 运行期接口值 + vtable | 编译期单态化 |
| 分发时机 | 运行时 | 编译期 |
| 适用场景 | 容器里存放多种具体类型、运行期决定调用 | 类型已知、追求零运行期开销 |

说明：

- 方法接收者写 `self: *Self` 表示通过指针调用并允许修改状态；`Shape.from(Rect, &rect)` 传入指针时接口共享原对象，传入具体值 `Rect` 时运行时会堆拷贝一份交给接口值保存。
- 接口值非法（例如未初始化或数据不完整）时动态调用会触发 `panic: invalid interface value`。
- 想把多个对象放在一起统一处理，可以组合接口值与循环，或在结构体里保存接口字段实现组合；klang 不提供继承、虚基类和析构函数，也不支持直接写 `class`。
- 若不需要运行期多态，优先用 `where T: Shape` 的泛型函数，避免 vtable 开销。

### where 静态约束

`where T: Interface` 是编译期约束，写在函数签名里。调用时编译器检查实参类型是否满足接口方法集；满足就直接单态化调用，不产生 vtable，也不需要写 `implements`。

#### 实例：where 约束

```klang
interface Ordered {
    fn gt(self: Self, other: Self) bool
}

const Score = struct {
    value: i32,
}

fn (self: Score) gt(other: Score) bool {
    return self.value > other.value
}

fn max(comptime T: type where T: Ordered, a: T, b: T) T {
    if (a.gt(b)) {
        return a
    }
    return b
}

fn main() Result(struct {}, ProcessError) {
    const s1: Score = Score{ .value = 10 }
    const s2: Score = Score{ .value = 20 }
    const m: Score = max(Score, s1, s2)
    std.io.println(m.value)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
20
```

### 泛型函数

泛型参数写在 `comptime` 后面：类型参数写 `: type`，值参数写具体类型（如 `comptime N: i32`）。调用时可以显式写实参，也可以省略并从运行时实参推断。

#### 实例

```klang
fn identity(comptime T: type, value: T) T {
    return value
}

const Box = struct(comptime T: type) {
    value: T,
}

fn main() Result(struct {}, ProcessError) {
    const a: i32 = identity(i32, 7)
    const b: i32 = identity(i32, 8)
    const box: Box([]const u8) = Box([]const u8){ .value = "klang" }
    std.io.println(a)
    std.io.println(b)
    std.io.println(box.value)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
7
8
klang
```

说明：

- 本版本 `where` 限制：一个参数只能写一个约束，只支持单个类型参数与单个接口约束；多约束、联合约束写了会报错。
- 泛型参数也可以用于数组长度等类型位置，例如 `fn make(comptime N: i32) [N]i32`。
- 单态化在编译期完成，运行时没有类型对象，也没有动态分发（显式构造的接口除外）。

---

## 15. klang comptime 编译期计算

`comptime` 是“让编译器先帮你算”，它是**部分求值**，不是宏系统，也不会生成字符串拼接代码。

- `comptime fn` 只能在编译期上下文调用，运行时调用会报错。
- `comptime 表达式` 在语义分析阶段求值并替换成常量。
- 编译期循环最多 100000 次，超了报 `comptime loop iteration limit exceeded`。
- 编译期常见错误：除零 `division by zero in comptime expression`、整数溢出 `integer overflow in comptime expression`。

### 实例

```klang
comptime fn square(x: i32) i32 {
    return x * x
}

fn main() Result(struct {}, ProcessError) {
    const n: i32 = comptime square(5)
    std.io.println(n)
    const arr: [comptime square(2)]i32 = .{ 1, 2, 3, 4 }
    std.io.println(arr.len)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
25
4
```

说明：`square(2)` 在编译期算出 4，所以数组类型是 `[4]i32`；如果写成 `[comptime square(3)]i32`，就需要 9 个元素。编译期能做的包括整数/布尔/浮点/字符串运算、局部变量与赋值、`if`/`while`/`for`/`switch`/`defer`、数组/结构体/元组字面量与访问、调用 `comptime fn` 与纯函数、泛型调用与值参数。

---

## 16. klang 内存与分配器

klang **没有隐式堆分配**。需要堆内存时，必须显式传入一个 `std.mem.Allocator`，并显式释放。

内置的 `std.heap.page_allocator` 可以直接使用，`Allocator` 常用方法：

- `alloc(T, n)` → `Result([]T, AllocError)`：分配 `n` 个 `T`。
- `dupe(T, slice)` → `Result([]T, AllocError)`：分配并复制切片。
- `realloc(slice, n)` → `Result([]T, AllocError)`：调整大小，失败时保留原切片。
- `free(slice)` → `struct {}`：释放内存。

分配后马上 `defer allocator.free(...)`，这是 klang 的资源清理习惯。

### 实例：显式分配与释放

```klang
fn main() Result(struct {}, ProcessError) {
    const allocator: std.mem.Allocator = std.heap.page_allocator
    const mem: Result([]u8, AllocError) = allocator.alloc(u8, 4)
    const buf: []u8 = switch (mem) {
        .ok as b => b,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "out of memory" } },
    }
    defer allocator.free(buf)
    buf[0] = 65
    buf[1] = 66
    std.io.println(buf[0])
    std.io.println(buf[1])
    return .{ .ok = .{} }
}
```

输出结果为：

```text
65
66
```

### 容器：ArrayList

`std.ArrayList(T)` 自带 allocator，适合大多数场景：

```klang
var list: std.ArrayList(i32) = std.ArrayList(i32).init(allocator)
defer list.deinit()
list.append(10)
```

常用方法：`append`、`appendSlice`、`pop`、`get`、`set`、`first`、`last`、`indexOf`、`contains`、`insert`、`orderedRemove`、`swapRemove`、`reverse`、`clearRetainingCapacity`、`ensureTotalCapacity`、`ensureUnusedCapacity`、`resize`、`shrinkRetainingCapacity`、`toOwnedSlice`；`.items` 是当前元素的切片视图。

`std.ArrayListUnmanaged(T)` 不存 allocator，每个需要分配的方法都要显式传 `allocator`，例如 `append(allocator, v)`、`deinit(allocator)`。

#### 实例：ArrayList

```klang
fn main() Result(struct {}, ProcessError) {
    const allocator: std.mem.Allocator = std.heap.page_allocator
    var list: std.ArrayList(i32) = std.ArrayList(i32).init(allocator)
    defer list.deinit()
    list.append(10)
    list.append(20)
    list.append(30)
    std.io.println(list.items.len)
    std.io.println(list.get(0))
    std.io.println(list.first())
    std.io.println(list.last())
    const popped: Optional(i32) = list.pop()
    std.io.println(Optional.unwrapOr(popped, 0))
    std.io.println(list.items.len)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
3
10
some(10)
some(30)
30
2
```

---

## 17. klang 类型转换

klang 没有 `@intCast`、`@truncate` 这类编译器魔法，所有数值转换都是写在目标类型上的标准库函数。普通赋值不会自动转换：`const a: i64 = i32Value` 不会编译通过。

| 函数 | 适用类型 | 检查 | 返回 |
|---|---|---|---|
| `T.from(x)` | 整数↔整数、整数↔浮点、浮点↔浮点 | 检查范围 | `Result(T, CastError)` |
| `T.truncate(x)` | 同类整数或同类浮点，目标更窄 | 不检查，高位丢弃 | `T` |
| `T.bitCast(x)` | 同宽整数↔整数、整数↔浮点、浮点↔浮点 | 无检查，位模式重解释 | `T` |
| `T.wrap(x)` | 仅整数，目标不宽于源 | 无检查，按模截断 | `T` |

`CastError = error{Overflow}`。

### 实例

```klang
fn main() Result(struct {}, ProcessError) {
    const x: i32 = -1
    const r: Result(i64, CastError) = i64.from(x)
    const v: i64 = switch (r) {
        .ok as n => n,
        .err => 0,
    }
    std.io.println(v)

    const small: u8 = u8.truncate(x)
    std.io.println(small)

    const wrapped: u8 = u8.wrap(300)
    std.io.println(wrapped)

    const f: f32 = 1.5
    const bits: u32 = u32.bitCast(f)
    std.io.println(bits)
    return .{ .ok = .{} }
}
```

输出结果为：

```text
-1
255
44
1069547520
```

---

## 18. klang 标准库常用模块

### std.io

`std.io.print(x)` 不换行，`std.io.println(x)` 追加换行。它们支持字符串/字节切片、`bool`、所有整数、所有浮点、错误集标签、命名结构体、空结构体、元组、`Optional`、`Result`、非 `u8` 数组/切片、指针、函数值、接口值和 `Allocator`。

```klang
fn main() Result(struct {}, ProcessError) {
    std.io.print("klang ")
    std.io.print("is ")
    std.io.println("fun")
    return .{ .ok = .{} }
}
```

输出结果为：

```text
klang is fun
```

### std.string

- `std.string.eql(a, b)` → `bool`
- `std.string.startsWith(s, prefix)` → `bool`
- `std.string.endsWith(s, suffix)` → `bool`
- `std.string.contains(s, needle)` → `bool`
- `std.string.indexOf(s, needle)` → `Optional(usize)`
- `std.string.trim(s)` → 去除首尾 ASCII 空白的子切片

此外 `std.string` 模块提供三个结构体类型与一个错误集：

- `std.string.String`：拥有的可变字节缓冲区（不保证 UTF-8，需 `deinit`）。
  - 静态：`init(allocator, source)` / `fromBytes(allocator, source)` → `Result(String, AllocError)`
  - 实例：`asSlice() → []u8`、`len() → usize`、`capacity() → usize`、`isEmpty() → bool`、`append(source) → Result(struct {}, AllocError)`（倍增扩容，需左值）、`asText() → Result(Text, Utf8Error)`、`charCount() → Result(usize, Utf8Error)`、`isValidUtf8() → bool`、`deinit()`（需左值）
- `std.string.Text`：保证合法 UTF-8 的不可变视图（不拥有内存）。
  - 静态：`from(source) → Result(Text, Utf8Error)`（失败为 `.err = .InvalidUtf8`）
  - 实例：`asSlice() → []const u8`、`byteLen() → usize`、`charCount() → usize`、`isEmpty() → bool`、`charAt(i) → Optional(u32)`、`sliceChars(start, end) → Optional(Text)`、`chars() → CharsIterator`
- `std.string.CharsIterator`：`chars()` 返回的自定义码点迭代器，`next() → Optional(u32)`（需左值）。
- `std.string.Utf8Error = error{InvalidUtf8}`。

### std.time

- `std.time.timestamp()` → 当前 Unix 秒数 `i64`
- `std.time.nanoTimestamp()` / `std.time.millis()` → 纳秒/毫秒时间戳 `i64`
- `std.time.sleep(ms)` → 休眠指定毫秒数，参数为非负整数

### std.iter

`std.iter` 提供惰性迭代器组合子，源支持数组、切片、字符串、整数范围。常用组合子：

- `zip(a, b)` → 元素为 `(A, B)` 元组，长度取较短者
- `enumerate(src)` → 元素为 `(usize, T)` 元组
- `filter(src, pred)`：`pred: fn(T) bool`
- `map(src, f)`：`f: fn(T) U`，`U` 不能是 `struct {}`
- `take(src, n)` / `skip(src, n)`
- 归约：`fold`、`any`、`all`、`count`
- 查找：`find`、`position`、`last`、`nth`
- 物化：`toSlice(allocator, it)` 消费有限迭代器并返回 `Result([]T, AllocError)`，调用方负责 `allocator.free`；耗尽后迭代器再 `next()` 返回 `.none`，分配失败返回 `.OutOfMemory`

> 类型标注：可使用 `var it: std.iter.Iterator(i32) = ...` 按元素类型校验初始化值（编译器同时兼容旧的 `std.iter.iterator` 类型别名）；`toSlice(allocator, it)` 已实现。组合子结果必须存入 `var` 变量后用 `while` 显式调用 `next()` 消费，不能直接用于 `for`。

#### 实例：std.iter 常用组合子

```klang
fn isEven(v: i32) bool {
    return v % 2 == 0
}

fn add(acc: i32, v: i32) i32 {
    return acc + v
}

fn main() Result(struct {}, ProcessError) {
    const nums: [4]i32 = .{ 1, 2, 3, 4 }
    var evens: std.iter.iterator = std.iter.filter(nums, isEven)
    while (true) {
        switch (evens.next()) {
            .some as v => std.io.println(v),
            .none => break,
        }
    }
    const zero: i32 = 0
    std.io.println(std.iter.fold(nums, zero, add))
    std.io.println(std.iter.count(nums))
    std.io.println(std.iter.any(nums, isEven))
    std.io.println(std.iter.all(nums, isEven))
    const found: Optional(i32) = std.iter.find(nums, isEven)
    std.io.println(Optional.unwrapOr(found, 0))
    const pos: Optional(usize) = std.iter.position(nums, isEven)
    std.io.println(Optional.unwrapOr(pos, 99))
    const last: Optional(i32) = std.iter.last(nums)
    std.io.println(Optional.unwrapOr(last, 0))
    return .{ .ok = .{} }
}
```

输出结果为：

```text
2
4
10
4
true
false
2
1
4
```

---

## 19. klang 并发

klang 没有 `go`、`async`、`await` 关键字，线程、任务、协程、异步都是标准库能力。`wasm32` 和 `freestanding` 目标不能使用线程、任务、异步、同步原语。

### std.thread

- `std.thread.spawn(worker, args)`：`worker` 返回 `Result(struct {}, E)`，`args` 是与参数匹配的元组，返回 `Result(Thread, ThreadError)`。
- `Thread.join()` → `Result(struct {}, ThreadError)`。
- `Thread.detach()` → `struct {}`。

### std.task

- `std.task.spawn(worker, args)`：`worker` 返回 `Result(T, E)`，返回 `Result(Task(T), TaskError)`；任务加入 `std.runtime` 统一调度器，与 `std.async` 共享同一调度器。
- `Task(T).join()` → `Result(T, TaskError)`，成功时传播 worker 的 ok 载荷。
- `Task(T).isDone()` → `bool`。

#### 实例：任务

```klang
const WorkError = error{Failed}

fn doubleIt(x: i32) Result(i32, WorkError) {
    return .{ .ok = x * 2 }
}

fn main() Result(struct {}, ProcessError) {
    const spawned: Result(Task(i32), TaskError) = std.task.spawn(doubleIt, .{ 21 })
    switch (spawned) {
        .ok as task => {
            switch (task.join()) {
                .ok as v => std.io.println(v),
                .err => std.io.println("task failed"),
            }
        },
        .err => std.io.println("spawn failed"),
    }
    return .{ .ok = .{} }
}
```

输出结果为：

```text
42
```

### std.coroutine

- `std.coroutine.start(worker, args)` → `Result(Coroutine, CoroutineError)`，只创建不执行。
- `Coroutine.resume()`：恢复执行直到 `std.coroutine.yield()` 或完成。
- `Coroutine.isDone()` → `bool`。
- `std.coroutine.yield()`：暂停当前协程并切回调用方。

#### 实例：协程

```klang
fn worker() Result(struct {}, CoroutineError) {
    std.coroutine.yield()
    return .{ .ok = .{} }
}

fn main() Result(struct {}, ProcessError) {
    const started: Result(Coroutine, CoroutineError) = std.coroutine.start(worker, .{})
    const c: Coroutine = switch (started) {
        .ok as v => v,
        .err => return .{ .err = .{ .tag = .Failed, .code = 1, .message = "create failed" } },
    }
    c.resume()
    c.resume()
    std.io.println(c.isDone())
    return .{ .ok = .{} }
}
```

输出结果为：

```text
true
```

### std.sync 与 std.async

- `std.sync.Mutex`：`init`、`lock`、`unlock`、`tryLock`、`deinit`。
- `std.sync.RwLock`：多读者单写者，写者优先。
- `std.sync.Condvar`：`wait(mutex)`、`signal`、`broadcast`。
- `std.sync.Atomic(T)`：`load`、`store`、`fetchAdd`、`fetchSub`、`swap`、`fetchAnd`、`fetchOr`、`fetchXor`、`cmpxchg`，所有操作 `seq_cst`。
- `std.sync.Channel(T)`：无界或带容量，`send`、`trySend`、`receive`、`tryReceive`、`close`、`len`、`isEmpty`、`isClosed`。
- `std.async.Future(T)`：`start`、`map`、`andThen`、`join`、`race`、`run`；`start` 提交到 `std.runtime` 统一调度器并立即返回 Future。
- `thread_local var name: T = init`：每个线程独立副本，首次访问时初始化。

---

## 20. klang 模块与 import

### 目录结构

```text
myapp/
  klang.mod            # 项目清单
  klang.lock           # 自动生成的锁文件（不要手写）
  main.klang           # 可执行入口
  util.klang           # 同模块的其他源文件（需显式 from self import）
  net/
    tcp.klang          # 按文件导入：from self import net/tcp as tcp
  test/
    math_test.klang    # 测试文件
  .klang/out/          # 构建产物目录（自动生成）
```

- 根目录（含子目录）所有非测试 `.klang` 文件属于同一个模块；目录只是文件路径的一部分，不再单独构成子包。
- 同模块内也必须显式 import：`from self import util as util`，通过 `util.helper(...)` 访问 `pub` 声明。
- 不同文件可有同名 `pub` 声明，通过文件别名区分；同一文件内重名报错。
- 非 `pub` 声明仅定义文件内可见，import 也看不到。
- `klang test` 发现三类测试：`*_test.klang`、`test/` 下的 `.klang` 与任意源码内嵌的 `test` 块，按相对路径排序运行；`klang build` 忽略测试块与测试文件。源码内嵌测试可访问同文件 `pub` 与非 `pub` 声明，跨文件只能访问 `pub` 声明。

### import 语法

唯一语法为 `from <模块> import <文件> as <文件别名>`，每行一条，不支持分组：

```klang
from self import util as util
from self import net/tcp as tcp
from github.com/user1/http import client as client1
from http2 import client as client2
```

- `<模块>` 三选一：`self`（当前模块）、模块别名（`klang.mod` 的 `require ... as` 定义）、完整模块逻辑名（取 `require` 默认版本）。
- `<文件>` 是相对模块根（跨模块时为缓存版本目录根）的路径，可含 `/` 子目录，不含 `.klang` 扩展名；支持关键字段段（含独立 `as`/`import` 段）和数字开头段（如 `from self import as as as_mod`、`from self import import as imp_mod`）。
- 模块/文件路径内不能有空格（`github . com`、`net /http` 报错），各路径段不能为空或 `.`/`..`（`./`、`../`、`//`、首尾 `/` 均拒绝）。
- `<文件别名>` 必写，是本地访问名；成员访问写 `文件别名.<pub声明>`，例如 `util.helper(21)`、`client1.Client.init()`。
- 模块别名只用于 import 的 `from`，不能直接访问成员（如 `http2.twice(1)` 报 `module alias 'http2' cannot access members directly; import a file with 'from http2 import <file> as <alias>'`）。
- 文件别名不能重复、不能与同模块任一 `pub` 声明（含 `pub extern fn`）同名、不能是关键字、`self` 或上下文关键字 `from`。
- 每个文件可声明同名 `pub` 声明，通过不同文件别名访问；同一文件内重名报错。
- 重复导入、旧 `import "path"` 与 `import (...)` 语法都会报错；看似 import 但不完整/非法的行在 `klang fmt` 中报 `invalid from-import declaration; expected 'from <module> import <file> as <alias>'`。

`util.klang`：

```klang
pub fn helper(x: i32) i32 {
    return x * 2
}
```

`main.klang`：

```klang
from self import util as util
fn main() Result(struct {}, ProcessError) {
    std.io.println(util.helper(21))
    return .{ .ok = .{} }
}
```

输出：`42`。

### 循环引用与多版本

- 同模块文件循环 import 报 `circular import dependency: a.klang -> b.klang -> a.klang`。
- 跨模块循环依赖报 `circular module dependency: A -> B -> A`；同一模块逻辑名加载了多个版本时路径标签带 `@<version>`，例如 `circular module dependency: github.com/user1/a@v1.0.0 -> github.com/user1/b -> github.com/user1/a@v1.0.0`。
- 模块别名只对定义它的项目生效，依赖方源码看不到根项目的 `require ... as` 别名（按未知模块报错）。
- 不同版本的类型不互通，如 `client1.Client` 与 `client2.Client` 是不同类型；跨版本传递需显式转换/适配。
- 多文件模块的顶层声明内部按文件改写为 `__f<file_id>$<name>`（`main` 保留原名）；单文件模块与 `extern` 符号保持原名。因此跨文件调用应写 import 由编译器改写，库对外稳定 C ABI 导出请用 `pub extern fn` 或单文件模块，不要依赖多文件模块中 `pub fn` 的未改写符号名。

### klang.mod

```klang
module github.com/user1/myapp
version v1.0.0

require (
    github.com/user1/http v1.2.3
    github.com/user1/http v2.0.0 as http2
)
```

- 只有 `module`、`version`、`require` 三种指令，没有 `alias` 块。
- 同一模块第一次出现是默认版本，不写 `as`；第二次及以后必须写 `as <模块别名>`。`klang get <module>@<version> as <alias>` 若首次引入模块会报错并提示先无 `as` 添加默认版本，再为额外版本加 `as`。
- 模块别名只在 `require ... as` 定义：项目内唯一、不得与模块逻辑名最后一段冲突、非关键字（含上下文关键字 `from` 与词法关键字 `test`）、非 `self`、只对当前项目有效；校验错误使用对应 `require` 行号。
- `require` 支持精确版本与版本范围（`^1.2.3`、`~1.2.3`、`>=1.0.0`、`1.x`、`*` 等），也支持 Git 源 `git <url> [ref <ref>]`。
- `klang.lock` 记录模块逻辑名、版本与 `h1:` 哈希，不记录模块别名；缓存被改过或锁哈希失配会提示运行 `klang get` 刷新锁文件与缓存（旧 `src/` 布局需重新获取）。旧缓存若只有 `src/` 目录布局，import 对应文件会报文件不存在并提示 `dependency cache uses the removed 'src/' layout, re-fetch it with 'klang get' or move files to the version root`。
- 依赖缓存布局为 `$KLANG_PATH/pkg/mod/<module>/<version>/<文件路径>.klang`（默认 `KLANG_PATH=~/.klang`），文件位于版本目录根，不再有 `src/` 优先。
- 需要拉远程依赖时设置 `KLANG_REGISTRY` 与 `KLANG_REGISTRY_PUBKEY`（Ed25519 公钥校验签名）。

---

## 21. klang 构建与工具链

### 常用构建命令

```bash
klang build                                  # 默认 Debug
klang run
klang test
klang test --filter "parse"
klang test --run "parse valid"
klang test --list
klang test --verbose
klang build -Doptimize=ReleaseSafe
klang build -Doptimize=ReleaseFast
klang build -Doptimize=ReleaseSmall
klang build -Dtarget=aarch64-linux          # 交叉构建
klang build -Dlto                           # 启用 LTO
```

- 支持的目标架构：`x86_64`、`x86`、`aarch64`、`arm`、`riscv64`、`wasm32`；OS：`linux`、`windows`、`macos`、`freestanding`；ABI：`gnu`、`musl`、`none`、`msvc`。
- 增量缓存位于 `.klang/out/<name>.cache`，输入没变就跳过重建。
- `klang fmt` 缩进 4 空格、左花括号不换行、运算符两侧空格、无分号、格式化幂等；支持最大行宽 100 列确定性折行（优先在顶层逗号或二元运算符后折行，续行额外缩进 4 空格，from-import 与不可切分 token 行允许超宽）。

### 命令行工具一览

| 命令 | 作用 |
|---|---|
| `klang build` | 构建当前项目到 `.klang/out/` |
| `klang run` | 构建并运行可执行文件 |
| `klang test [--filter <text>] [--run <name>] [--list] [--verbose]` | 发现并运行全部 `test` 块 |
| `klang fmt` / `klang fmt -d` / `klang fmt -w` | 格式化 / 显示差异 / 写回 |
| `klang vet` | 只做解析和语义检查，不写产物 |
| `klang get` | 校验本地缓存并重写锁文件 |
| `klang get <module>@<version> [as <alias>]` | 拉取/校验指定版本并更新清单与锁文件；新模块首次不能直接带 `as`（报错并给出提示） |
| `klang mod tidy` | 清理未使用 `require`、规范化清单、解析版本范围并刷新现有依赖缓存与锁文件；不会自动补齐源码中缺失的 `require`（用 `klang get` 添加） |
| `klang mod download` | 预下载全部依赖（设置 `KLANG_REGISTRY` 时联网下载缺失依赖，未配置时校验本地缓存并更新 `klang.lock`） |
| `klang doc [pkg]` | 无参数按 `file <相对路径>` 分组输出当前项目声明；带参数时匹配依赖完整逻辑名/模块别名（不接受最后一段简写）或同模块文件路径（如 `net/tcp`） |
| `klang version` | 输出版本信息 |
| `klang list` | 递归展开依赖树与 `as` 别名映射（逐层缩进；已展开 `module@version` 与循环去重，缓存缺失清单停止展开） |

### 编译错误怎么看

- 文件级错误格式：`<path>:<line>:<col>: error: <message>`。
- 命令行级错误格式：`error: <message>`。
- 编译失败时错误在 stderr，退出码为 1。
- 运行时致命错误（数组/切片越界或逆序、移位越界、整数溢出、除零/取余零、非法接口值、非法联合字段访问、显式 `panic`）统一向 stderr 输出 `panic: ...` 并调用 `abort()` 异常终止，不可恢复。
- `main` 返回 `.err` 属于可恢复错误出口，仍将 stdout 刷新并重定向到 stderr，输出 `error: <Tag>: <message>` 并以 `code` 退出（`code` 为 0 时按 1 处理）。

---

## 22. 新手常见错误清单

| 现象/报错 | 原因 | 怎么改 |
|---|---|---|
| `semicolons are not allowed in klang` | 行尾写了 `;` | 删掉分号，用换行分隔语句 |
| `variable declaration '...' requires an explicit type annotation` | `var x = 1` / `const x = 1` | 写成 `var x: i32 = 1` / `const x: i32 = 1` |
| `tuple destructuring requires an explicit type annotation` | `const (a, b) = pair` | 写成 `const (a, b): (i32, i32) = pair` |
| `for item binding '...' requires an explicit type` | `for xs as x` 或用了 `_` | 写 `for xs as x: i32`，不要用 `_` |
| `redeclaration of '...' in inner scope is not allowed` | 内层块重新声明了外层同名变量 | 改个名字，或去掉类型只做赋值 |
| `'undefined' is only allowed as uninitialized placeholder of a 'var' declaration` | 在 `const`、参数、返回值、字段里用了 `undefined` | 只在 `var name: T = undefined` 里用 |
| `use of uninitialized variable '...'` | 读取前还没在所有路径上初始化 | 先赋值，确保分支都覆盖 |
| `undefined type 'void'` / `undefined identifier 'void'` | 使用已移除的 `void` | 改用 `struct {}` 和 `.{}` |
| `missing return in function '...'` | 非 `struct {}` 函数存在没返回的路径 | 所有路径显式 `return` |
| `main must return 'Result(struct {}, ProcessError)'` | 入口签名不对 | 改成规范唯一签名 |
| `cannot assign to immutable variable '...'` / `cannot assign to immutable target` | 给 `const` 变量或 `const` 结构体字段赋值 | 需要修改就改成 `var` |
| `cannot assign to captured constant` | 闭包给捕获的不可变变量赋值 | 外层改成 `var` |
| `expected type '...', found '...'` | 类型不匹配或做了不允许的隐式转换 | 用 `T.from`/`truncate`/`bitCast`/`wrap` 显式转换 |
| `struct '...' expects N field(s), found M` | 结构体字面量缺少字段 | 写全所有字段，或先用 `undefined` 再逐字段赋值 |
| `field '...' of struct '...' is private to its file` | 跨文件访问了非 `pub` 字段 | 给字段加 `pub`，或提供同文件静态构造函数 |
| `type '...' does not satisfy interface '...'` | 接口 `from` 时方法签名不完全匹配 | 对齐接收者形式、参数、返回类型与 `Self` |
| `panic: index out of bounds` | 数组/切片索引越界或切片逆序 | 检查下标与长度；保证 `start <= end` |
| `panic: integer overflow` | 整数加减乘、取负或 `minInt / -1` 溢出 | 运算前检查范围，改用更宽整数类型 |
| `panic: division by zero` | 整数除以或取余 0 | 先判断除数非零并通过 `Result` 报错 |
| `panic: shift amount out of range` | 移位量为负或达到位宽 | 把移位量限制在 `[0, 位宽)` |
| `panic: invalid interface value` | 接口值为空 data 或未知 vtable | 只用合法 `Interface.from` 构造接口值 |
| `panic: invalid union field access` | 读取的联合字段与当前活动标签不匹配 | 先用 `switch` 匹配标签再读取 |
| `panic: <message>` | 代码显式调用 `panic(...)` | 仅用于程序逻辑无法继续的情况；可恢复错误改用 `Result` |
| `not a compile-time constant` | `comptime` 引用了运行时才确定的值 | 改成运行期代码 |
| `std.iter.map function must not return struct {}` | `map` 回调返回空结构体 | 让回调返回有载荷的类型 |
| `not supported on wasm32/freestanding targets` | 目标平台不支持线程/协程/同步原语 | 换目标平台或去掉相关代码 |

额外注意：

- 没有 `try` / `?` / `catch`，错误传播必须显式 `switch` + `return`。
- 没有 `errdefer`，错误清理必须显式写。
- 接口不会自动转换：`const g: Greeter = p` 是错的，要写 `Greeter.from(Person, &p)`。
- `T.from` 返回 `Result`，不是直接返回 `T`。
- 数组是 `[N]T`，不是 `[T; N]`。

---

## 23. klang 与 Go 的对比

| 特性 | Go | klang |
|---|---|---|
| 源文件扩展名 | `.go` | `.klang` |
| 入口函数 | `func main()` | `fn main() Result(struct {}, ProcessError)` |
| 语句分隔 | 分号可选 | 禁止分号，只能用换行 |
| 变量声明 | `x := 1` / `var x int = 1` | `const x: i32 = 1` / `var x: i32 = 1` |
| 结构体定义 | `type Book struct { Title string }` | `const Book = struct { title: []const u8 }` |
| 结构体零值 | 字段自动零值 | 必须完整字面量或 `undefined` |
| 方法定义 | `func (b *Book) Print()` | `fn (self: *Book) print() struct {}` |
| 错误处理 | `error` 接口 + `if err != nil` | 错误集 + `Result(T, E)` + `switch` |
| 泛型 | 类型参数方括号 | `comptime T: type` + `where` 约束 |
| 接口 | 隐式实现 | `where` 静态约束 + `Interface.from` 显式构造 |
| 内存管理 | GC + 隐式堆分配 | 显式 `Allocator` + `defer` 释放 + 容器 |
| 并发模型 | goroutine + channel | 标准库线程/任务/协程/异步/通道 |
| 可变性 | 默认可变 | `var` 可变、`const` 不可变，且必须显式声明 |
| 类型转换 | 显式 `T(x)` | `T.from` / `truncate` / `bitCast` / `wrap` |
| 编译期能力 | 常量表达式 | `comptime fn` + 编译期部分求值 |

---

## 24. 练习与下一步

按顺序做，每步都能独立运行：

1. **Hello 与算术**：写 `main` 打印 `1 + 2 * 3`，体会入口签名、无分号和显式返回。
2. **变量与作用域**：写一个外层 `var x: i32`，在内部块里给它赋值，再故意在内部重新声明同名变量观察报错。
3. **结构体与方法**：定义 `Point` 结构体，写 `fn (self: *Point) move(dx: i32, dy: i32) struct {}` 修改字段，打印结果。
4. **`for` 与 `while`**：分别用 `for` 遍历数组和 `0..n` 范围；写一个不用 `for` 的 `while` 索引循环。
5. **`switch` 与 `Result`**：实现 `parse(text: []const u8) Result(i32, ParseError)`，在 `main` 里用 `switch` 拆包并映射为 `ProcessError`。
6. **`Optional` 与组合子**：用 `Optional.unwrapOr`、`Optional.mapOr`、`Result.isOk` 处理有值和空值。
7. **接口**：定义 `Greeter` 接口和 `Person` 类型，用 `Greeter.from(Person, &p)` 构造接口值并调用方法。
8. **泛型与 comptime**：写一个带 `where` 约束的泛型函数，再写一个 `comptime fn` 平方函数并用于数组长度。
9. **分配器与 `defer`**：用 `std.heap.page_allocator` 分配一段 `[]u8`，写入内容并打印，用 `defer allocator.free` 释放。
10. **类型转换**：分别演示 `i64.from`、`u8.truncate`、`u32.bitCast`、`u8.wrap` 的成功与失败路径。
11. **模块与 import**：建一个带 `klang.mod` 的项目，写 `helper.klang`、子目录文件和测试文件，用 `from self import helper as helper` 显式导入后运行 `klang test`。
12. **并发**：用 `std.task.spawn` 启动任务并取回结果，用 `std.coroutine` 体验 `yield`/`resume`。

常用验证命令：

```bash
klang run
klang test
klang fmt -d
```

下一步：阅读 [spec-v1.1.md](spec-v1.1.md) 的完整规则、ABI 说明与实现状态。

---

## 25. 附录：规范与实现状态

规范已经定稿、且当前编译器已对齐的功能：

- `std.iter.Iterator(T)` 类型标注与按元素类型校验、`std.iter.toSlice(allocator, it)` 物化
- `build.klang` 的 `std.Build` 宿主 API（`standardTargetOptions`/`addExecutable`/`installArtifact`/`linkLib`）
- `klang fmt` 100 列确定性折行
- `klang mod download` 联网预下载缺失依赖
- `enum` / `union` / `union(enum)` 打印

> 本文与正式规范冲突时，以 [spec-v1.1.md](spec-v1.1.md) 为准。
