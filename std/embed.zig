// 构建期胶水：将顶层 std/ klang 项目嵌入编译器二进制。
// 标准库源码本身均以 klang 代码形式存放在本目录。
pub const manifest_source = @embedFile("klang.mod");
pub const prelude_source = @embedFile("prelude.klang");
pub const string_source = @embedFile("string.klang");
pub const iter_source = @embedFile("iter.klang");
pub const array_list_source = @embedFile("array_list.klang");
pub const mem_source = @embedFile("mem.klang");
