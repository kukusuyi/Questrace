// Math coordinates, y up. A segment is either a line or a cubic Bézier.
export interface FunctionPlot {
  y_label?: string
  x_ticks: number[]
  y_ticks: number[]
  segments: number[][]
  guides?: number[][]
  open?: number[][]
  closed?: number[][]
}

// Only emit fixed SVG elements and numeric attributes. Never accept SVG markup
// or path strings from recognition, a saved draft or a remote snapshot.
export function plotSVG(p?: FunctionPlot): string {
  if (!p || !p.segments?.length) return ''
  const {
    x_ticks: xt,
    y_ticks: yt,
    segments,
    guides = [],
    open = [],
    closed = [],
  } = p
  const numbers = (a: number[], limit: number) =>
    Array.isArray(a) &&
    a.length <= limit &&
    a.every((v) => Number.isFinite(v) && Math.abs(v) <= 1e6)
  const rows = (a: number[][], ...sizes: number[]) =>
    Array.isArray(a) &&
    a.length <= 64 &&
    a.every((r) => numbers(r, 8) && sizes.includes(r.length))
  if (
    !numbers(xt, 16) ||
    !numbers(yt, 16) ||
    !rows(segments, 4, 8) ||
    !rows(guides, 4) ||
    !rows(open, 2) ||
    !rows(closed, 2)
  )
    return ''
  const xs = [0, ...xt],
    ys = [0, ...yt]
  for (const row of [...segments, ...guides, ...open, ...closed]) {
    row.forEach((v, i) => (i % 2 ? ys : xs).push(v))
  }
  const loX = Math.min(...xs),
    hiX = Math.max(...xs)
  const loY = Math.min(...ys),
    hiY = Math.max(...ys)
  const k = Math.min(244 / Math.max(1, hiX - loX), 164 / Math.max(1, hiY - loY))
  const ox = 157 - ((hiX + loX) * k) / 2,
    oy = 116 + ((hiY + loY) * k) / 2
  const x = (n: number) => +(ox + n * k).toFixed(2)
  const y = (n: number) => +(oy - n * k).toFixed(2)
  const label =
    typeof p.y_label === 'string' && /^[a-zA-Z0-9()']{1,10}$/.test(p.y_label)
      ? p.y_label
      : 'y'
  const path = (r: number[]) => {
    const pts = r.map((v, i) => (i % 2 ? y(v) : x(v)))
    return `M${pts[0]} ${pts[1]}${r.length === 8 ? 'C' : 'L'}${pts.slice(2).join(' ')}`
  }
  const a = x(0),
    b = y(0)
  const tx = xt.filter(Boolean),
    ty = yt.filter(Boolean)
  const dots = (points: number[][], fill: string) =>
    points
      .map(
        ([u, v]) =>
          `<circle cx="${x(u)}" cy="${y(v)}" r="4" fill="${fill}" stroke-width="2"/>`,
      )
      .join('')
  const tickOnLine = (i: number) =>
    segments.some((r) => r[1] === i && r[0] < 0 && r[2] === 0 && r[3] === i)
  const originAbove = segments.some(
    (r) =>
      r[0] < 0 && r[1] < 0 && r[r.length - 2] === 0 && r[r.length - 1] === 0,
  )
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 332 232" width="332" height="232">
  <rect width="332" height="232" fill="white"/>
  <g stroke="#394456" fill="none" stroke-width="1.35">
    <path d="M10 ${b}H308 M${a} 220V12 ${tx.map((i) => `M${x(i)} ${b}v-5`).join(' ')} ${ty.map((i) => `M${a} ${y(i)}h5`).join(' ')}"/>
    <path fill="#394456" d="M308 ${b}l-10 -4 2 4 -2 4Z M${a} 12l-4 10 4 -2 4 2Z"/>
    <path d="${guides.map(path).join(' ')}" stroke-dasharray="3 3"/>
  </g>
  <g font-family="Times New Roman,serif" fill="#1c283a" font-size="17" text-anchor="middle" stroke="white" stroke-width="3" paint-order="stroke">
    ${tx.map((i) => `<text x="${x(i)}" y="${b + 19}">${i}</text>`).join('')}
    ${ty.map((i) => `<text text-anchor="end" x="${a - 8}" y="${y(i) + (tickOnLine(i) ? -6 : 5)}">${i}</text>`).join('')}
    <g font-style="italic" font-size="18">
      <text x="320" y="${b + 5}">x</text>
      <text text-anchor="${a > 245 ? 'end' : 'start'}" x="${a + (a > 245 ? -9 : 9)}" y="20">${label}</text>
      <text x="${a - 12}" y="${b + (originAbove ? -8 : 19)}">O</text>
    </g>
  </g>
  <g stroke="#104c86" stroke-linecap="round" stroke-width="2.8" fill="none">
    <path d="${segments.map(path).join(' ')}"/>
    ${dots(open, 'white')}${dots(closed, '#104c86')}
  </g></svg>`
}
