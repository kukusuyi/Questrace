export const latexDelimiters = [
  { left: '$$', right: '$$', display: true },
  { left: '\\[', right: '\\]', display: true },
  { left: '$', right: '$', display: false },
  { left: '\\(', right: '\\)', display: false },
]

const explicitLatexDelimiterPattern = /(\$\$[\s\S]*?\$\$|\\\[[\s\S]*?\\\]|(?<!\\)\$[^$]+(?<!\\)\$|\\\([\s\S]*?\\\))/
const optionPrefixPattern = /^\s*([A-Za-z]\s*[.、)|]|[0-9]+\s*[.、)])\s+/
const mathDominantPattern = /^[A-Za-z0-9\s\\{}[\]()_^|=+\-*/<>,.:;'`~!?%&]+$/
const cjkPattern = /[\u3400-\u9fff]/
const cjkSeparatorPattern = /([\u3400-\u9fff\u3000-\u303f\uff00-\uffef])/
const mathSignalPattern =
  /\\[a-zA-Z]+|[_^=<>]|(?:\b[a-zA-Z]+\s*\([^)]*\))|(?:[A-Za-z0-9)][+\-*/][A-Za-z0-9(])/

export function hasMath(content = '') {
  return explicitLatexDelimiterPattern.test(content) || mathSignalPattern.test(content)
}

function isMathDominantLine(line: string) {
  return mathDominantPattern.test(line) && !cjkPattern.test(line)
}

function wrapRawLatexLine(line: string) {
  const trimmed = line.trim()
  if (!trimmed) {
    return line
  }

  const prefix = line.match(optionPrefixPattern)?.[0] ?? ''
  const body = line.slice(prefix.length)
  if (isMathDominantLine(body)) {
    return prefix + wrapChunkIfNeeded(body)
  }

  return line.split(cjkSeparatorPattern).map(wrapChunkIfNeeded).join('')
}

function wrapChunkIfNeeded(chunk: string) {
  if (!mathSignalPattern.test(chunk)) {
    return chunk
  }

  const leadingWhitespace = chunk.match(/^\s*/)?.[0] ?? ''
  const trailingWhitespace = chunk.match(/\s*$/)?.[0] ?? ''
  const trimmed = chunk.trim()
  return `${leadingWhitespace}\\(${trimmed}\\)${trailingWhitespace}`
}

function normalizeLineBreaks(content: string) {
  let normalized = ''

  for (let index = 0; index < content.length; index += 1) {
    const char = content[index]
    const next = content[index + 1]

    if (char === '\r') {
      if (next === '\n') {
        index += 1
      }
      normalized += '\n'
      continue
    }

    if (char !== '\\') {
      normalized += char
      continue
    }

    // 保留 LaTeX 换行命令（\\）成对出现，避免把第二个反斜杠误判为转义换行。
    if (next === '\\') {
      normalized += '\\\\'
      index += 1
      continue
    }

    // 字面量 \r\n 是完整转义序列，即使下一行以英文字母开头也应还原为换行。
    if (next === 'r' && content[index + 2] === '\\' && content[index + 3] === 'n') {
      normalized += '\n'
      index += 3
      continue
    }

    // \n、\r 后紧跟英文字母时可能是 LaTeX 命令前缀（如 \neq、\right），保持原样。
    if ((next === 'n' || next === 'r') && !/[a-z]/.test(content[index + 2] ?? '')) {
      normalized += '\n'
      index += 1
      continue
    }

    normalized += char
  }

  return normalized
}

export function normalizeLatexContent(content: string) {
  const normalizedLineBreaks = normalizeLineBreaks(content)

  // 先保留显式公式（含跨行公式），只在公式之外逐行识别无定界符的数学表达式。
  return normalizedLineBreaks
    .split(explicitLatexDelimiterPattern)
    .map((segment, index) =>
      index % 2 ? segment : segment.split('\n').map(wrapRawLatexLine).join('\n'),
    )
    .join('')
}
