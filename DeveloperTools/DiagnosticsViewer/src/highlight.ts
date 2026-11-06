/** Lexical-only JavaScript highlighting; never evaluates code or injects HTML. */
const TOKEN_PATTERN = /\/\*[\s\S]*?\*\/|\/\/[^\r\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|[A-Za-z_$][\w$]*|\d+(?:\.\d+)?|\s+|./g;
const KEYWORDS = new Set(['const','let','var','await','async','return','throw','new','if','else','try',
  'catch','finally','function','class','import','export','from','true','false','null','undefined',
  'for','while','of','in','break','continue','switch','case','default','yield','typeof','instanceof']);

export function tokenizeJavaScript(value: string): { token: string; kind: 'comment' | 'string' | 'keyword' | 'number' | '' }[] {
  return (value.match(TOKEN_PATTERN) || []).map(token => ({
    token,
    kind: token.startsWith('//') || token.startsWith('/*') ? 'comment' :
      /^['"`]/.test(token) ? 'string' : KEYWORDS.has(token) ? 'keyword' :
      /^\d/.test(token) ? 'number' : '',
  }));
}
