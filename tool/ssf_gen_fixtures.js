/*
 * Gera test/fixtures/ssf/cases.json com a saída do SSF do SheetJS real, para
 * o teste de conformidade do port em Dart (test/ssf_test.dart).
 *
 * Uso (o fuso precisa ser UTC, pois o SheetJS usa a hora local em datenum):
 *
 *   TZ=UTC node tool/ssf_gen_fixtures.js <pasta-do-sheetjs>
 *
 * <pasta-do-sheetjs> é a pasta que contém dist/xlsx.full.min.js e
 * bits/20_jsutils.js (o repositório do SheetJS 0.20.3). Também pode ser
 * passada pela variável de ambiente SHEETJS_DIR.
 */
'use strict';
process.env.TZ = 'UTC';
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const root = process.argv[2] || process.env.SHEETJS_DIR;
if (!root) {
	console.error('uso: TZ=UTC node tool/ssf_gen_fixtures.js <pasta-do-sheetjs>');
	process.exit(2);
}
if (new Date(2020, 6, 1).getTimezoneOffset() !== 0) {
	console.error('rode com TZ=UTC');
	process.exit(2);
}
const XLSX = require(path.resolve(root, 'dist/xlsx.full.min.js'));
const SSF = XLSX.SSF;

/* Funções internas (datenum, numdate, parseDate, parse_isodur) vêm dos bits. */
const jsutils = {};
vm.createContext(jsutils);
vm.runInContext(fs.readFileSync(path.resolve(root, 'bits/20_jsutils.js'), 'utf8') +
	'\n;this.__x = {datenum, numdate, parseDate, parse_isodur};', jsutils);
const U = jsutils.__x;

/* PRNG determinístico (mulberry32) */
let seed = 0x5EED1234;
function rnd() {
	seed |= 0; seed = seed + 0x6D2B79F5 | 0;
	let t = Math.imul(seed ^ seed >>> 15, 1 | seed);
	t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
	return ((t ^ t >>> 14) >>> 0) / 4294967296;
}
function pick(a) { return a[Math.floor(rnd() * a.length)]; }

/* ---- codificação de valores ---- */
function encVal(v) {
	if (v === null || v === undefined) return null;
	if (typeof v === 'number') return { n: Object.is(v, -0) ? '-0' : String(v) };
	if (typeof v === 'string') return { s: v };
	if (typeof v === 'boolean') return { b: v };
	if (v instanceof Date) return { d: v.getTime() };
	throw new Error('valor não suportado');
}
function run(fn) {
	try { return { r: fn() }; } catch (e) { return { e: String(e && e.message || e).slice(0, 120) }; }
}

/* ---- valores ---- */
const VALUES = [
	0, -0, 1, -1, 0.5, -0.5, 1.5, 2.5, -2.5, 12, 123, 1234, 12345, 123456, 1234567,
	12345678, 123456789, 1234567890, 2147483647, 2147483648, -2147483648, -2147483649,
	1e10, 1e11, 12345678901, 123456789012, 1e15, 1e16, 1e20, 1e21, 1.23e25, -1e21,
	1e-10, -1e-10, 1e-7, 1.5e-7, 1e-5, 0.001, 0.1 + 0.2, 0.3, 1 / 3, 2 / 3, -1 / 3,
	12345.6789, -12345.6789, 0.999, 0.9999999, 3.14159, 2.718281828, 45000, 45000.5,
	45000.999999, 45000.123456, 44927.75, 45291.99999, 60, 59, 61, 0.25, 0.75,
	1.0000001, 2958465, 2958465.9999999, 2958466, 1462, 100, 1000, 1000000, 0.0001,
	99.995, 1.005, 123.456, -0.001, 0.05, 1234.5, -1234.5, 0.000123, 7, 42.42,
	NaN, Infinity, -Infinity, 5e-324, 1.7976931348623157e308,
	'', 'abc', '123', '-5', ' 12 ', '1e3', 'TRUE', 'texto com espaço', '0x1F', '1.',
	true, false, null,
	new Date(Date.UTC(2024, 0, 15, 10, 30, 0)), new Date(Date.UTC(1900, 0, 1)),
	new Date(Date.UTC(1900, 1, 28, 12)), new Date(Date.UTC(1900, 2, 1)),
	new Date(Date.UTC(1899, 11, 31)), new Date(Date.UTC(2000, 1, 29, 23, 59, 59, 999)),
	new Date(Date.UTC(1970, 0, 1)), new Date(Date.UTC(1904, 0, 1, 6)),
];

/* ---- formatos ---- */
const FORMATS = [];
function addF(f) { if (FORMATS.indexOf(f) === -1) FORMATS.push(f); }
for (const k of Object.keys(SSF.get_table())) addF(SSF.get_table()[k]);
[
	'"$"#,##0_);\\("$"#,##0\\)', '"$"#,##0_);[Red]\\("$"#,##0\\)', '"$"#,##0.00_);\\("$"#,##0.00\\)',
	'"$"#,##0.00_);[Red]\\("$"#,##0.00\\)', '_(* #,##0_);_(* \\(#,##0\\);_(* "-"_);_(@_)',
	'_("$"* #,##0_);_("$"* \\(#,##0\\);_("$"* "-"_);_(@_)', '_(* #,##0.00_);_(* \\(#,##0.00\\);_(* "-"??_);_(@_)',
	'_("$"* #,##0.00_);_("$"* \\(#,##0.00\\);_("$"* "-"??_);_(@_)',
	'_(* #,##0_);_(* (#,##0);_(* "-"_);_(@_)', '_(* #,##0.00_);_(* (#,##0.00);_(* "-"??_);_(@_)',
	// pt-BR e comuns
	'#,##0.00', '"R$ "#,##0.00', '[$R$-416] #,##0.00;[RED]-[$R$-416] #,##0.00', 'dd/mm/yyyy',
	'dd/mm/yyyy hh:mm:ss', '[hh]:mm:ss', 'hh:mm AM/PM', '0.00%', '0.00E+00', '# ?/?', '# ??/??', '@',
	';;;', '0;-0;"zero";@', '[>100]0;[<=100]0.00', '[Red]0.00', '_(* #,##0.00_)', '* #,##0',
	'\\R\\$ 0.00', 'mmm', 'mmmm', 'mmmmm', 'ddd', 'dddd', 'yyyy', 'yy', 'y', 'yyy', 'B2yyyy-mm-dd',
	'B1dd/mm/yyyy', 'B2dddd', 'e', 'ee', 'ss.000', 'hh:mm:ss.0', 'hh:mm:ss.00', 'mm:ss.000', '[s]', '[m]',
	'[mm]:ss', '[ss].00', '[s].000', 'dd.mm.yyyy', 'd"."m', 'd\\.m', 'yyyy-mm-ddThh:mm:ss',
	'yyyy-mm-dd hh:mm:ss', 'm/d/yyyy h:mm AM/PM', 'h:mm:ss A/P', 'h AM/PM', 'hh AM/PM mm',
	'[$-416]dddd, d" de "mmmm" de "yyyy', '[$-F800]dddd, mmmm dd, yyyy', '[$-409]h:mm:ss AM/PM',
	'General', 'general', 'GENERAL', 'General;-General', '0', '0.0', '0.000', '0.0000000000', '#', '#.#',
	'#.##', '#,#', '#,##0', '#,##0.000', '#,##0.0', '###,###', '##,###', '#,###', '###,##0.00',
	'###,###.00', '#,###.00', '00000', '000-00-0000', '(###) ###-####', '00,000.00', '0,0', '#,##0,',
	'#,##0,,', '0.0,,"M"', '0%', '0.0%', '%0', '0.00%%', '0.00E+0', '0.0E-00', '##0.0E+0', '###.0E+0',
	'#0.0E+0', '0E+0', '0.000E+00', '0.00E-00', '# ?/2', '# ?/4', '# ??/16', '# ???/100', '?/?',
	'??/??', '0/0', '# #/#', '0 0/0', '? ?/?', '#?/?', '$#,##0.00', '$ #,##0', '"$"#,##0.00_);("$"#,##0.00)',
	'0.00;[Red]-0.00', '0.00_);(0.00)', '0.00_);[Red](0.00)', '#,##0_);[Red](#,##0)', '"Total: "0',
	'0" un"', '0 "kg"', '@" texto"', '"texto "@', '@@', '0;0;0;@', '0.00;-0.00;0.00;"txt: "@',
	'[=0]"zero";[<0]"neg";0.0', '[>=1000]#,##0,"K";0', '[<1]0.00%;0', '[Blue][>0]0;[Red][<0]-0;0',
	'[Color10]0.00', '[green]0', '0.00 ', ' 0.00', '0.00;;', ';0', '0;', '"a;b"0', '[h]:mm', '[h]:mm:ss.0',
	'h:mm:ss.000', 'hh"h"mm', 'mm/dd/yyyy', 'd/m/yy', 'dd-mmm-yy', 'mmm d, yyyy', 'dddd, mmmm d, yyyy',
	'yyyy"年"m"月"d"日"', 'h:mm 上午/下午', 'm', 'mm', 'mmmmmm', 'd', 'dd', 'h', 'hh', 'hhh', 's', 'sss',
	'M', 'MM', 'D', 'Y', 'HH:MM', 'H:M:S', 'h:m:s', 'am/pm', 'a/p', 'A', 'hh:mm A', 'hh.mm', 'ss.0',
	'g', 'gg', 'ggge', 'b', 'bbbb', 'mmss.0', '0.0#', '0.##', '#.00', '.00', '.##', '0.', '#.', '00.00',
	'##0.00', '#0.0#', '?.??', '??.??', '0.??', '#,##0.?', '000.000', '0000.0', '# ?/?;-# ?/?',
	'0.00\\ "€"', '#,##0.00 [$€-1]', '[$€-2] #,##0.00', '#,##0.00 €', '0x', 'xyz', 'W', 'GEN', '[',
	'[Red', '"unterminated', '0;0;0;0;0', '\\', '_', '*', '0*', '* 0', '0_', '#,##0.00_ ;[Red]-#,##0.00\\ ',
	'[mm]:ss.00', '0000-00', '00-00', '0\\-0', '##-##', '0.0.0', '0..0', '0,000', '0,0.00', '#,0',
	'0.0e+0', 'E+0', '0E+', '#E+0', '0.0E+0 ', '(0)', '(0.00)', '0)', '(#,##0)', '\\(0\\)', '-0', '+0',
	'0-', '[$-409]mmmm d, yyyy', '[$USD] 0.00', '[$$-409]#,##0.00', '[DBNum1]0', '[ENG][$-409]0',
	'0 ?/?', '# ?/10', '#  ?/?', '#/#', '?', '??', '0?', '#?', '0.?', '0 0', '0 00', '1234', '0 1', '#1',
	'yyyy-mm-dd', 'yyyy/mm/dd hh:mm', 'dd/mm/yy h:mm;@', '[$-F400]h:mm:ss AM/PM', 'm/d/yy h:mm;@',
	'm/d;@', '[$-416]mmm-yy;@', 'h:mm;@', 'General;General;General;General', 'General Number',
	'0;General', 'General;0', '#,##0.00;-#,##0.00', '#,##0.00;(#,##0.00)', '#,##0.00;[Red]\\-#,##0.00',
	'R$ #,##0.00;[Red]-R$ #,##0.00', '"R$" #,##0.00', '[$R$ -416]#,##0.00', '[$-416]#,##0.00',
	'#,##0.00_);[Red](#,##0.00)', '0.000%', '0.00000000000000000000000000000000', '0.00E+000',
	'0.0000000000000000000000000E+00', '##########', '#########0', '0000000000000', '#,##0.00000000000000',
	'0.##########', '#.##########', '# ?????????/?????????', '0 ?????/?????', 'hh:mm:ss AM/PM;@',
	'[<=9999999]###-####;(###) ###-####', '[>=100000]0,"k";0', '[=1]"um";[=2]"dois";0', '[>0.5]0.0;0',
	'[<-1]"menos";"outro"', '[>1]0;[<-1]0', 'dd/mm/yyyy;@', '"Data: "dd/mm/yyyy', 'yyyy-mm-dd"T"hh:mm:ss',
	'[h]', '[hh]', '[hhh]', '[m]:ss', '[mm]', '[s].0', '[ss]', '[hm]', '[H]:MM', 'h:mm:ss.0000',
	's.0', 's.00', 'ss.00', '.0', 'hh:mm:ss.', 'dd/mm/yyyy hh:mm:ss.000', 'mm:ss.0;@', 'h"h "m"m"',
	'@;@', '@;0', '0 @;0', '0;@', '0;0;@', 'x@', '"a"@"b"', '\\@', '"@"', '"0"@', 'General@',
	'#,##0.00;-#,##0.00;"-"', '#,##0;-#,##0;-', '0.0;-0.0;0.0;@', '0;-0;;@', ';;;@', ';-0;0',
	'[Red]General', '[Blue]@', '0.00_ ', '0.00_-', '0.00*-', '**0', '0 _ 0', '0 * 0',
].forEach(addF);

/* ---- formatos aleatórios (fuzz) ---- */
const FUZZ_TOKENS = [
	'0', '0', '#', '#', '?', '.', '.', ',', '%', 'E+', 'E-', '/', ' ', '-', '(', ')', '$', '"x"', '"ab"',
	'\\-', '\\.', '\\x', '_)', '_(', '* ', '*-', 'd', 'dd', 'ddd', 'mm', 'mmm', 'm', 'yy', 'yyyy', 'h', 'hh',
	's', 'ss', '.0', '.00', ':', 'AM/PM', 'A/P', 'a', '[h]', '[mm]', '[ss]', '[Red]', '[>10]', '[<0]',
	'[=0]', '[$€-416]', '[$-409]', '@', ';', 'General', 'e', 'b', 'B2', '1', '25', 'x', 'k', '!', '^', '&',
	"'", '~', '{', '}', '<', '>', '=', 'W', '"', '[', 'Q',
];
const FUZZ = [];
for (let i = 0; i < 2500; ++i) {
	const n = 1 + Math.floor(rnd() * 6);
	let f = '';
	for (let k = 0; k < n; ++k) f += pick(FUZZ_TOKENS);
	if (FORMATS.indexOf(f) === -1 && FUZZ.indexOf(f) === -1) FUZZ.push(f);
}

/* ---- casos de format ---- */
const vIndex = [];
const VAL_ENC = VALUES.map(encVal);
const out = { values: VAL_ENC, format: [] };
function fmtCase(f, opts, idxs) {
	const c = { f: f };
	if (opts) c.o = opts;
	const list = idxs || VALUES.map((_, i) => i);
	if (idxs) c.v = idxs;
	const fmt = typeof f === 'object' ? f.i : f;
	c.r = list.map(i => run(() => SSF.format(fmt, VALUES[i], opts ? JSON.parse(JSON.stringify(opts)) : undefined)));
	out.format.push(c);
}
// índices da tabela
for (let i = -1; i <= 90; ++i) fmtCase({ i: i });
[164, 200, 391, 392].forEach(i => fmtCase({ i: i }));
for (const f of FORMATS) fmtCase(f);
// date1904 nos formatos de data e alguns numéricos
for (const f of FORMATS) if (SSF.is_date(f) || f === 'General' || f === '0.00') fmtCase(f, { date1904: true });
// dateNF e table
fmtCase({ i: 14 }, { dateNF: 'dd/mm/yyyy' });
fmtCase('m/d/yy', { dateNF: 'yyyy-mm-dd hh:mm' });
fmtCase('General', { dateNF: 'dd/mm/yyyy' });
for (const i of [14, 27, 200, 4, 5, 0]) fmtCase({ i: i }, { table: { 14: 'yyyy-mm-dd', 200: '0.000', 4: '' } });
// fuzz: subconjunto de valores
const FUZZ_VALS = [0, 1, 2, 5, 9, 13, 16, 34, 38, 41, 44, 46, 50, 52, 60, 64, 72, 88, 89, 93, 99, 100, 101, 102];
for (const f of FUZZ) {
	const idxs = [];
	for (const i of FUZZ_VALS) if (rnd() < 0.55 && i < VALUES.length) idxs.push(i);
	if (idxs.length === 0) idxs.push(1);
	fmtCase(f, null, idxs);
}

/* ---- números aleatórios em formatos quentes ---- */
function randNum() {
	const r = rnd();
	if (r < 0.15) return Math.floor((rnd() - 0.5) * 2e6);
	if (r < 0.3) return Math.round((rnd() - 0.5) * 2e6) / 100;
	if (r < 0.4) return Math.round(rnd() * 1e9) / 1e4;
	if (r < 0.5) return (rnd() - 0.5) * Math.pow(10, Math.floor(rnd() * 44) - 22);
	if (r < 0.6) return Number((rnd() * 1000).toFixed(Math.floor(rnd() * 6)));
	if (r < 0.7) return Math.pow(10, Math.floor(rnd() * 40) - 20) * (rnd() < 0.5 ? 1 : -1);
	if (r < 0.8) return (rnd() - 0.5) * Math.pow(2, Math.floor(rnd() * 120) - 60);
	return (rnd() - 0.3) * Math.pow(10, Math.floor(rnd() * 24) - 8);
}
const RAND = { formats: ['General', '0', '0.00', '#,##0', '#,##0.00', '0%', '0.00%', '0.00E+00', '##0.0E+0',
	'# ?/?', '# ??/??', '#,##0.00;[Red]-#,##0.00', '"R$ "#,##0.00', '0.0#', '#.##', '00000', '#,##0.000',
	'_(* #,##0.00_);_(* \\(#,##0.00\\);_(* "-"??_);_(@_)', '0.000E+00', '?/?', '#,##0,', '0.0%'], cases: [] };
for (let i = 0; i < 6000; ++i) {
	const v = randNum();
	RAND.cases.push([encVal(v).n, RAND.formats.map(f => run(() => SSF.format(f, v)))]);
}
out.rand = RAND;

/* ---- datas aleatórias ---- */
const DRAND = { formats: ['dd/mm/yyyy', 'dd/mm/yyyy hh:mm:ss', 'm/d/yy h:mm', '[h]:mm:ss', '[h]:mm:ss.000',
	'yyyy-mm-dd hh:mm:ss.00 AM/PM', 'hh:mm:ss.0', 'mmss.0', 'dddd, d" de "mmmm" de "yyyy', 'h:mm AM/PM', '[mm]:ss',
	'ddd mmm d yyyy', 'B2yyyy/mm/dd', 'e'], cases: [] };
for (let i = 0; i < 4000; ++i) {
	const r = rnd();
	let v;
	if (r < 0.3) v = Math.floor(rnd() * 80000);
	else if (r < 0.6) v = rnd() * 80000;
	else if (r < 0.8) v = Math.floor(rnd() * 80000) + Math.round(rnd() * 86400) / 86400;
	else if (r < 0.9) v = Math.floor(rnd() * 80000) + Math.round(rnd() * 86400000) / 86400000;
	else v = rnd() * 3;
	DRAND.cases.push([encVal(v).n, DRAND.formats.map(f => run(() => SSF.format(f, v))),
		DRAND.formats.map(f => run(() => SSF.format(f, v, { date1904: true })))]);
}
out.drand = DRAND;

/* ---- is_date ---- */
out.isDate = FORMATS.concat(FUZZ).map(f => [f, run(() => SSF.is_date(f))]);

/* ---- parse_date_code ---- */
const PDC = [];
const pdcVals = VALUES.filter(v => typeof v === 'number');
for (let i = 0; i < 3000; ++i) pdcVals.push(rnd() < 0.5 ? rnd() * 100000 : Math.floor(rnd() * 3000000) + rnd());
pdcVals.push(0.99999999, 59.999999999, 60.5, 61, 1, 2958465.99999, 1e-7, 0.000011574);
for (const v of pdcVals) {
	for (const d1904 of [false, true]) {
		const r = SSF.parse_date_code(v, { date1904: d1904 });
		PDC.push([encVal(v).n, d1904, false, r && !isNaN(r.T) ? [r.D, r.T, String(r.u), r.y, r.m, r.d, r.H, r.M, r.S, r.q] : null]);
	}
}
for (const v of [1, 59, 60, 61, 0, 25569, 45000.25, 100.5]) {
	const r = SSF.parse_date_code(v, {}, true);
	PDC.push([String(v), false, true, [r.D, r.T, String(r.u), r.y, r.m, r.d, r.H, r.M, r.S, r.q]]);
}
out.parseDateCode = PDC;

/* ---- datenum / numdate ---- */
const DN = [];
const dnDates = [Date.UTC(1899, 11, 30), Date.UTC(1899, 11, 31), Date.UTC(1900, 0, 1), Date.UTC(1900, 1, 28),
	Date.UTC(1900, 1, 28, 23, 59, 59, 999), Date.UTC(1900, 2, 1), Date.UTC(1904, 0, 1), Date.UTC(1903, 11, 31),
	Date.UTC(1970, 0, 1), Date.UTC(2000, 0, 1, 12), Date.UTC(2024, 1, 29, 6, 30, 15, 250), Date.UTC(9999, 11, 31),
	Date.UTC(1800, 0, 1), Date.UTC(1, 0, 1)];
for (let i = 0; i < 1500; ++i) dnDates.push(Math.floor(Date.UTC(1890, 0, 1) + rnd() * 6e12));
for (const ms of dnDates) for (const d1904 of [false, true]) DN.push([ms, d1904, String(U.datenum(new Date(ms), d1904))]);
out.datenum = DN;
const ND = [];
const ndVals = [0, 1, 59, 59.5, 60, 60.5, 61, 61.25, 100, 1462, 25569, 45000.5, 45000.123456789, 2958465.999, -1, -1000.5, 0.5];
for (let i = 0; i < 1500; ++i) ndVals.push(rnd() * 100000 - 1000);
for (const v of ndVals) {
	const r = U.numdate(v);
	ND.push([String(v), typeof r === 'number' ? { n: String(r) } : r.getTime()]);
}
out.numdate = ND;

/* ---- parseDate / parse_isodur ---- */
const PD = [];
['2024-01-15', '2024-1-5', '0099-01-01', '2024-13-01', '2024-02-30', '2024-01-15T10:30', '2024-01-15T10:30:15',
	'2024-01-15 10:30:15.5', '2024-01-15T10:30:15.123456', '2024-01-15T10:30:15Z', '2024-01-15T10:30:15.250Z',
	'2024-01-15T10:30:15+03:00', '2024-01-15T10:30:15-02:30', '12:30', '12:30:45', '12:30:45.5', '25:61:61',
	'2024', '2024-06', 'abc', '', '1900-02-29', '1900-01-01T00:00:00', '+002024-01-15T00:00:00Z'].forEach(s => {
	const d = U.parseDate(s);
	const d2 = U.parseDate(s, true);
	PD.push([s, isNaN(d.getTime()) ? null : d.getTime(), isNaN(d2.getTime()) ? null : d2.getTime()]);
});
out.parseDate = PD;
const ID = [];
['PT12H30M00S', 'PT1H', 'PT45M', 'PT30S', 'PT1.5S', 'PT0S', 'P1D', 'P1DT2H', 'P1Y', 'P1M', 'PT', 'xPT2H',
	'abc', 'PT100H59M59S', 'PT.5S'].forEach(s => {
	try { ID.push([s, { n: String(U.parse_isodur(s)) }]); } catch (e) { ID.push([s, null]); }
});
out.isodur = ID;

/* ---- general direto ---- */
out.general = [];
for (let i = 0; i < 4000; ++i) {
	const v = randNum();
	out.general.push([encVal(v).n, run(() => SSF.format('General', v))]);
}

/* ---- load / tabela (por último: altera o estado global) ---- */
const LD = [];
LD.push(['load', '0.000', null, SSF.load('0.000')]);
LD.push(['load', '0.000', null, SSF.load('0.000')]);
LD.push(['load', '#,##0.000', 200, SSF.load('#,##0.000', 200)]);
LD.push(['load', 'General', null, SSF.load('General')]);
LD.push(['load', 'dd/mm/yyyy', null, SSF.load('dd/mm/yyyy')]);
LD.push(['format', 200, 1234.5678, SSF.format(200, 1234.5678)]);
LD.push(['table', JSON.parse(JSON.stringify(SSF.get_table()))]);
out.load = LD;

const dest = path.resolve(__dirname, '..', 'test', 'fixtures', 'ssf', 'cases.json');
fs.mkdirSync(path.dirname(dest), { recursive: true });
fs.writeFileSync(dest, JSON.stringify(out));
let n = 0;
for (const c of out.format) n += c.r.length;
n += RAND.cases.length * RAND.formats.length + DRAND.cases.length * DRAND.formats.length * 2;
n += out.isDate.length + PDC.length + DN.length + ND.length + PD.length * 2 + ID.length + out.general.length;
console.log('casos: ' + n + ' -> ' + dest);
