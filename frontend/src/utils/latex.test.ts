import { describe, expect, it } from 'vitest'

import { normalizeLatexContent } from './latex'

describe('normalizeLatexContent', () => {
  it('turns literal escaped newlines into real line breaks without wrapping them as math', () => {
    const input = String.raw`第一步：由 $x+1=2$ 得 $x=1$。\n第二步：代入检验。`

    const normalized = normalizeLatexContent(input)

    expect(normalized).toBe('第一步：由 $x+1=2$ 得 $x=1$。\n第二步：代入检验。')
    expect(normalized).not.toContain(String.raw`\(\n\)`)
  })

  it('normalizes literal CRLF and CR escapes', () => {
    const input = String.raw`第一行\r\nSecond line\r第三行`

    expect(normalizeLatexContent(input)).toBe('第一行\nSecond line\n第三行')
  })

  it('normalizes escaped newlines before English text', () => {
    const input = String.raw`First step\nSecond step`

    expect(normalizeLatexContent(input)).toBe('First step\nSecond step')
  })

  it('normalizes real CRLF and CR line endings', () => {
    const input = '第一行\r\n第二行\r第三行'

    expect(normalizeLatexContent(input)).toBe('第一行\n第二行\n第三行')
  })

  it('preserves LaTeX commands and LaTeX line breaks at escape boundaries', () => {
    const input = String.raw`$a \neq b$，$\nu$，$\nabla$，$\not$，$\newline$，$\right)$，$\rho$，$\rightarrow$，$x \\ y$，$z \\[6pt] w$`

    const normalized = normalizeLatexContent(input)

    expect(normalized).toBe(input)
    expect(normalized).not.toContain('\n')
  })

  it('decodes escaped CRLF next to LaTeX commands', () => {
    const input = String.raw`$a \neq b$\r\n$\rightarrow$`

    expect(normalizeLatexContent(input)).toBe('$a \\neq b$\n$\\rightarrow$')
  })
})
