part of 'ssf.dart';

// Tabelas do SSF (bits/10_ssf.js e bits/11_ssfutils.js do SheetJS 0.20.3).

const List<List<String>> _days = [
  ['Sun', 'Sunday'],
  ['Mon', 'Monday'],
  ['Tue', 'Tuesday'],
  ['Wed', 'Wednesday'],
  ['Thu', 'Thursday'],
  ['Fri', 'Friday'],
  ['Sat', 'Saturday'],
];

const List<List<String>> _months = [
  ['J', 'Jan', 'January'],
  ['F', 'Feb', 'February'],
  ['M', 'Mar', 'March'],
  ['A', 'Apr', 'April'],
  ['M', 'May', 'May'],
  ['J', 'Jun', 'June'],
  ['J', 'Jul', 'July'],
  ['A', 'Aug', 'August'],
  ['S', 'Sep', 'September'],
  ['O', 'Oct', 'October'],
  ['N', 'Nov', 'November'],
  ['D', 'Dec', 'December'],
];

/// `SSF_init_table`: built-in formats.
const Map<int, String> _initTable = {
  0: 'General',
  1: '0',
  2: '0.00',
  3: '#,##0',
  4: '#,##0.00',
  9: '0%',
  10: '0.00%',
  11: '0.00E+00',
  12: '# ?/?',
  13: '# ??/??',
  14: 'm/d/yy',
  15: 'd-mmm-yy',
  16: 'd-mmm',
  17: 'mmm-yy',
  18: 'h:mm AM/PM',
  19: 'h:mm:ss AM/PM',
  20: 'h:mm',
  21: 'h:mm:ss',
  22: 'm/d/yy h:mm',
  37: '#,##0 ;(#,##0)',
  38: '#,##0 ;[Red](#,##0)',
  39: '#,##0.00;(#,##0.00)',
  40: '#,##0.00;[Red](#,##0.00)',
  45: 'mm:ss',
  46: '[h]:mm:ss',
  47: 'mmss.0',
  48: '##0.0E+0',
  49: '@',
  56: '"上午/下午 "hh"時"mm"分"ss"秒 "',
};

/// `SSF_default_map`: indices that, when missing, use another table index.
const Map<int, int> _defaultMap = {
  5: 37, 6: 38, 7: 39, 8: 40, //
  23: 0, 24: 0, 25: 0, 26: 0, //
  27: 14, 28: 14, 29: 14, 30: 14, 31: 14, //
  50: 14, 51: 14, 52: 14, 53: 14, 54: 14, //
  55: 14, 56: 14, 57: 14, 58: 14, //
  59: 1, 60: 2, 61: 3, 62: 4, //
  67: 9, 68: 10, //
  69: 12, 70: 13, 71: 14, //
  72: 14, 73: 15, 74: 16, 75: 17, //
  76: 20, 77: 21, 78: 22, //
  79: 45, 80: 46, 81: 47, //
  82: 0,
};

/// `SSF_default_str`: accounting formats with no equivalent in the table.
const Map<int, String> _defaultStr = {
  5: '"\$"#,##0_);\\("\$"#,##0\\)',
  63: '"\$"#,##0_);\\("\$"#,##0\\)',
  6: '"\$"#,##0_);[Red]\\("\$"#,##0\\)',
  64: '"\$"#,##0_);[Red]\\("\$"#,##0\\)',
  7: '"\$"#,##0.00_);\\("\$"#,##0.00\\)',
  65: '"\$"#,##0.00_);\\("\$"#,##0.00\\)',
  8: '"\$"#,##0.00_);[Red]\\("\$"#,##0.00\\)',
  66: '"\$"#,##0.00_);[Red]\\("\$"#,##0.00\\)',
  41: '_(* #,##0_);_(* \\(#,##0\\);_(* "-"_);_(@_)',
  42: '_("\$"* #,##0_);_("\$"* \\(#,##0\\);_("\$"* "-"_);_(@_)',
  43: '_(* #,##0.00_);_(* \\(#,##0.00\\);_(* "-"??_);_(@_)',
  44: '_("\$"* #,##0.00_);_("\$"* \\(#,##0.00\\);_("\$"* "-"??_);_(@_)',
};

/// `SSFImplicit` (bits/11_ssfutils.js): implicit formats that Excel uses for
/// indices not stored in the file. Note: entries 41..44 are copied verbatim
/// from SheetJS, where `'\('` in JS becomes just `(`.
const Map<int, String> _implicit = {
  5: '"\$"#,##0_);\\("\$"#,##0\\)',
  6: '"\$"#,##0_);[Red]\\("\$"#,##0\\)',
  7: '"\$"#,##0.00_);\\("\$"#,##0.00\\)',
  8: '"\$"#,##0.00_);[Red]\\("\$"#,##0.00\\)',
  23: 'General', 24: 'General', 25: 'General', 26: 'General', //
  27: 'm/d/yy', 28: 'm/d/yy', 29: 'm/d/yy', 30: 'm/d/yy', 31: 'm/d/yy', //
  32: 'h:mm:ss', 33: 'h:mm:ss', 34: 'h:mm:ss', 35: 'h:mm:ss', //
  36: 'm/d/yy',
  41: '_(* #,##0_);_(* (#,##0);_(* "-"_);_(@_)',
  42: '_("\$"* #,##0_);_("\$"* (#,##0);_("\$"* "-"_);_(@_)',
  43: '_(* #,##0.00_);_(* (#,##0.00);_(* "-"??_);_(@_)',
  44: '_("\$"* #,##0.00_);_("\$"* (#,##0.00);_("\$"* "-"??_);_(@_)',
  50: 'm/d/yy', 51: 'm/d/yy', 52: 'm/d/yy', 53: 'm/d/yy', 54: 'm/d/yy', //
  55: 'm/d/yy', 56: 'm/d/yy', 57: 'm/d/yy', 58: 'm/d/yy', //
  59: '0',
  60: '0.00',
  61: '#,##0',
  62: '#,##0.00',
  63: '"\$"#,##0_);\\("\$"#,##0\\)',
  64: '"\$"#,##0_);[Red]\\("\$"#,##0\\)',
  65: '"\$"#,##0.00_);\\("\$"#,##0.00\\)',
  66: '"\$"#,##0.00_);[Red]\\("\$"#,##0.00\\)',
  67: '0%',
  68: '0.00%',
  69: '# ?/?',
  70: '# ??/??',
  71: 'm/d/yy',
  72: 'm/d/yy',
  73: 'd-mmm-yy',
  74: 'd-mmm',
  75: 'mmm-yy',
  76: 'h:mm',
  77: 'h:mm:ss',
  78: 'm/d/yy h:mm',
  79: 'mm:ss',
  80: '[h]:mm:ss',
  81: 'mmss.0',
};

/// `bad_formats` (bits/11_ssfutils.js): invalid formats written by other
/// tools and the fix applied by `SSF__load`.
const Map<String, String> _badFormats = {
  'd.m': 'd\\.m',
};
