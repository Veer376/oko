/** Persistent JavaScript cell compilation for the isolated CUA evaluator.
 * Derived from the MIT-licensed async REPL utility previously used by this project.
 */
import { parse, type Node } from 'acorn';

// Only top-level persisted declarations pass through this list. Nested lexical
// variables remain local JavaScript. Global __proto__ has a prototype setter;
// undefined/NaN/Infinity cannot be assigned; the helpers must remain callable.
const reservedPersistentBindings = new Set([
  'globalThis',
  '__cuaInternalLogs',
  '__proto__',
  'undefined',
  'NaN',
  'Infinity',
  'cua',
  'nodeRepl',
  'console',
]);

export function wrapAsync(code: string): string {
  // Never "repair" invalid code by removing outer parentheses: the original
  // utility did this on parser failure and could turn an invalid parenthesized
  // native-action statement into a valid, executable action.
  const trimmed = code.trim();
  // Prefer the script grammar when it is unambiguously a single declaration.
  // Parenthesizing a named function/class turns it into an expression, and
  // `let [name] = rhs` can become the unrelated `let[name] = rhs` assignment.
  // Both silently discard the persistent binding expected in a REPL.
  let isDeclaration = false;
  try {
    const script = parse(trimmed, {
      ecmaVersion: 'latest',
      allowAwaitOutsideFunction: true,
      allowReturnOutsideFunction: true,
    });
    isDeclaration =
      script.body.length === 1 &&
      (script.body[0].type === 'VariableDeclaration' ||
        script.body[0].type === 'FunctionDeclaration' ||
        script.body[0].type === 'ClassDeclaration');
  } catch {
    // Anonymous function expressions and object literals can be valid inside
    // parentheses even when they are not standalone script declarations.
  }
  // Never swallow transformation errors (e.g. reserved helper names).
  if (isDeclaration) return `(async () => {\n${persistDeclarations(trimmed)}\n})()`;
  try {
    // Parse without executing and allow top-level await in an expression.
    parse(`(${trimmed}\n)`, { ecmaVersion: 'latest', allowAwaitOutsideFunction: true });
    return `(async () => (${trimmed}\n))()`;
  } catch {
    // A cell containing statements cannot fit inside one expression.
  }
  // Keep transformer failures outside the parser's catch: a refused reserved
  // binding must fail closed, never fall back to executing it as an expression.
  return `(async () => {\n${persistDeclarations(trimmed)}\n})()`;
}

// Async cells need a wrapper, but its lexical scope must not discard the
// bindings users create. Only program-level declarations become session
// properties; nested functions and blocks retain normal lexical semantics.
function persistDeclarations(code: string): string {
  const program = parse(code, {
    ecmaVersion: 'latest',
    allowAwaitOutsideFunction: true,
    allowReturnOutsideFunction: true,
  });
  type Ast = Node & Record<string, any>;
  const pattern = (node: Ast): string => {
    switch (node.type) {
      case 'Identifier':
        if (reservedPersistentBindings.has(node.name))
          throw new SyntaxError(`Reserved REPL binding ${node.name}`);
        return `globalThis[${JSON.stringify(node.name)}]`;
      case 'RestElement':
        return `...${pattern(node.argument)}`;
      case 'AssignmentPattern':
        return `${pattern(node.left)} = ${code.slice(node.right.start, node.right.end)}`;
      case 'ArrayPattern':
        return `[${node.elements.map((child: Ast | null) => (child ? pattern(child) : '')).join(',')}${node.elements.at(-1) === null ? ',' : ''}]`;
      case 'ObjectPattern':
        return `{${node.properties
          .map((property: Ast) => {
            if (property.type === 'RestElement') return pattern(property);
            const key = code.slice(property.key.start, property.key.end);
            return `${property.computed ? `[${key}]` : key}: ${pattern(property.value)}`;
          })
          .join(',')}}`;
      default:
        throw new SyntaxError(`Unsupported declaration pattern ${node.type}`);
    }
  };
  const edits: Array<{ start: number; end: number; text: string }> = [];
  const hoisted: string[] = [];
  for (const statement of program.body as Ast[]) {
    if (statement.type === 'VariableDeclaration') {
      edits.push({
        start: statement.start,
        end: statement.end,
        text: statement.declarations
          .map((declaration: Ast) => {
            if (
              !declaration.init &&
              statement.kind === 'var' &&
              declaration.id.type === 'Identifier'
            ) {
              const target = pattern(declaration.id);
              return `if (!Object.prototype.hasOwnProperty.call(globalThis, ${JSON.stringify(declaration.id.name)})) ${target} = undefined;`;
            }
            const value = declaration.init
              ? code.slice(declaration.init.start, declaration.init.end)
              : 'undefined';
            return `(${pattern(declaration.id)} = (${value}));`;
          })
          .join('\n'),
      });
    } else if (
      (statement.type === 'FunctionDeclaration' || statement.type === 'ClassDeclaration') &&
      statement.id
    ) {
      const assignment = `${pattern(statement.id)} = (${code.slice(statement.start, statement.end)});`;
      if (statement.type === 'FunctionDeclaration') hoisted.push(assignment);
      edits.push({
        start: statement.start,
        end: statement.end,
        text: statement.type === 'FunctionDeclaration' ? '' : assignment,
      });
    }
  }
  const last = program.body.at(-1) as Ast | undefined;
  if (last?.type === 'ExpressionStatement') {
    edits.push({
      start: last.start,
      end: last.end,
      text: `return (${code.slice(last.expression.start, last.expression.end)});`,
    });
  }
  for (const edit of edits.sort((a, b) => b.start - a.start))
    code = code.slice(0, edit.start) + edit.text + code.slice(edit.end);

  if (!hoisted.length) return code;
  // Directive prologues are semantically significant: putting a hoisted
  // assignment before "use strict" silently turns strict cells into sloppy
  // cells. Acorn marks the exact leading directive statements (including ASI).
  // The other edits are all after them, so their original end offsets still
  // refer to the same positions in the transformed code.
  let directiveEnd = 0;
  for (const statement of program.body as Ast[]) {
    if (statement.type !== 'ExpressionStatement' || typeof statement.directive !== 'string') break;
    directiveEnd = statement.end;
  }
  return `${code.slice(0, directiveEnd)}\n${hoisted.join('\n')}\n${code.slice(directiveEnd)}`;
}
