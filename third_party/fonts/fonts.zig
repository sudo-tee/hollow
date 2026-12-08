/// Compile-time embedded font data for hollow.
pub const regular = @embedFile("JetBrainsMono-Regular.ttf");
pub const bold = @embedFile("JetBrainsMono-Bold.ttf");
pub const italic = @embedFile("JetBrainsMono-Italic.ttf");
pub const bold_italic = @embedFile("JetBrainsMono-BoldItalic.ttf");
pub const nerd = @embedFile("JetBrainsMonoNerdFont-Regular.ttf");
pub const symbols_nerd = @embedFile("SymbolsNerdFontMono-Regular.ttf");
pub const symbols = @embedFile("NotoSansSymbols2-Regular.ttf");
/// Shipped beside the executable in `fonts/` instead of embedded: at 16 MB it
/// dominated the exe size, and antivirus scans the whole image on every launch.
pub const cjk_file = "NotoSansMonoCJKsc-Regular.otf";
pub const install_dir = "fonts";
