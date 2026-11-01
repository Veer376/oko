/** Persistent JavaScript cell compilation for the isolated CUA evaluator.
 * Derived from the MIT-licensed async REPL utility previously used by this project.
 */
import vm from 'node:vm';
import { parse, type Node } from 'acorn';

export function wrapAsync(code: string): string {
  const trimmed = stripReplWrapper(code);
  try {
    // Parse without executing, and allow await in an expression. A plain
    // Function constructor rejects await and incorrectly treats it as a body.
    parse(`(${trimmed}\n)`, { ecmaVersion: 'latest', allowAwaitOutsideFunction: true });
    return `(async () => (${trimmed}\n))()`;
  } catch {
    return `(async () => {\n${persistDeclarations(trimmed)}\n})()`;
  }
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
        if (['globalThis', '__cuaInternalLogs'].includes(node.name))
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
  return hoisted.join('\n') + '\n' + code;
}

function stripReplWrapper(code: string): string {
  const trimmed = code.replace(/^\s+|\s+$/g, '');
  if (trimmed.startsWith('(') && trimmed.endsWith(')')) {
    try {
      new vm.Script(trimmed);
      return trimmed;
    } catch {
      return trimmed.slice(1, -1);
    }
  }
  return code;
}
