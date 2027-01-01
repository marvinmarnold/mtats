// SPDX-License-Identifier: MIT
// The score pane: why the number moved, how to score higher, and two boards of one's own work. It only draws:
// every number comes with the board it is given.
import type { EngineInterface, UiPressArgument } from 'claude-code'

import type { Board, Cause, Loss, Row, Rows } from '../types'
import { BAR, cut, pad, grouped, short } from './score'

export const PANE = 'mtats-score'
const WIDE = 60
const GAP = 3
// What a row takes beside its name: the rank, both figures and the spaces between them.
const FIGURES = 14

const CAUSES: Record<Loss, { label: string; advice: string }> = {
  reread: { label: 'Re-reading', advice: 'Start a new session when the task changes, or /compact a long one.' },
  store: { label: 'Storing new context', advice: 'Ask for the part you need, not whole files and logs.' },
  start: { label: 'First turns of new sessions', advice: 'Keep the first ask small, and trim what loads: CLAUDE.md, plugins, MCP servers.' },
  pause: { label: 'Coming back after an hour', advice: 'It is all stored again. /compact before a long break, or start a new session.' },
}
const REASON = 'Each token Claude writes is a point, but only part of it counts: the more a turn re-reads the conversation and stores new context, the smaller that part.'
const WARNING = 'Not worth it: longer answers just to score. They use up your limit, and the score cannot tell a long answer from a useful one. Ask for what you need.'

type Side = 'most' | 'share'
type Cell = { text: string; bold?: boolean }

const groupsOf = (board: Board): { key: keyof Rows; head: string; line?: string }[] => [
  ...(board.written > 0 ? [{ key: 'sessions' as const, head: 'Sessions today' }] : []),
  ...(board.isRead ? [
    { key: 'projects' as const, head: 'Projects, last 7 days' },
    { key: 'days' as const, head: `Days, last ${board.dayCount} days`, ...(board.isFirstDay ? { line: 'Your first day. Days start tomorrow.' } : {}) },
  ] : []),
]

const cellsOf = (rows: Row[], side: Side, head: string, width: number, most: number): Cell[] => {
  if (!rows.length) return side === 'share' ? [{ text: head }, { text: `none with ${BAR / 1000}k yet` }] : []
  const named = Math.max(4, width - FIGURES)
  return [{ text: head }, ...rows.slice(0, most).map((row, i) => {
    const points = short(row.points).padStart(6)
    const percent = `${row.percent}%`.padStart(4)
    const figures = side === 'most' ? `${points} ${percent}` : `${percent} ${points}`
    return { text: `${i + 1} ${pad(cut(row.name, named), named)} ${figures}`, bold: i === 0 }
  })]
}

const TITLES: Record<Side, string> = { most: 'Most points', share: `Best share, ${BAR / 1000}k+ written` }

// Each line as its two columns, or as one where the boards stand one after the other.
const linesOf = (board: Board, columns: number): Cell[][] => {
  const groups = groupsOf(board)
  if (!groups.length) return []
  if (columns < WIDE) {
    return (['most', 'share'] as const).flatMap(side => [[{ text: TITLES[side] }], ...groups.flatMap(g =>
      (g.line ? [{ text: g.line }] : cellsOf(board[side][g.key], side, g.head, columns, 3)).map(cell => [cell]))])
  }
  const width = Math.floor((columns - GAP) / 2)
  const padded = (cell?: Cell): Cell => ({ ...cell, text: (cell?.text ?? '').padEnd(width + GAP) })
  return [[padded({ text: TITLES.most }), { text: TITLES.share }], ...groups.flatMap(g => {
    if (g.line) return [[{ text: g.line }]]
    const left = cellsOf(board.most[g.key], 'most', g.head, width, 5)
    const right = cellsOf(board.share[g.key], 'share', g.head, width, 5)
    return Array.from({ length: Math.max(left.length, right.length) }, (_, i) => [padded(left[i]), right[i] ?? { text: '' }])
  })]
}

type Elements = Pick<ReturnType<EngineInterface['ui']['resolve']>, 'Box' | 'Text' | 'Button'>
export type Copied = { isCopied: boolean; card: string } | null

const COPIED = 'Copied. Paste it anywhere.'
const NOT_COPIED = 'Could not copy. Select it here:'

export const drawBoard = ({ Box, Text, Button }: Elements, board: Board, copied: Copied, columns: number, onCopy: (press: UiPressArgument) => unknown) => {
  if (!board.hasFile) return <Text>No finished turn yet. The score starts with the next one.</Text>
  const blank = (key: string) => <Text key={key}> </Text>
  const [counted, reading, storing] = board.split
  const isToday = board.written > 0
  const head = `Token score  ${grouped(board.score)} today`
    + (isToday ? `, ${counted}% counted` : '') + (isToday && board.usual !== null ? ` (your last days: ${board.usual}%)` : '')
  const tip = (c: Cause) => (
    <Box key={c.cause} flexDirection="column">
      <Box paddingLeft={2}><Text>{`${CAUSES[c.cause].label} took ${c.percent}%${c.name ? `, most in ${c.name}` : ''}.`}</Text></Box>
      <Box paddingLeft={4}><Text>{CAUSES[c.cause].advice}</Text></Box>
    </Box>
  )
  const last = board.last
  return (
    <Box flexDirection="column">
      <Text>{head}</Text>
      {isToday && board.isRead && (
        <Box><Button key="copy" label={copied ? (copied.isCopied ? COPIED : NOT_COPIED) : 'Copy card'} onPress={onCopy} /></Box>
      )}
      <Box key="rest" flexDirection="column" overflowY="scroll">
        {blank('a')}
        {copied && <Box flexDirection="column">{copied.card.split('\n').map((line, i) => <Text key={String(i)}>{line}</Text>)}{blank('b')}</Box>}
        <Text>{REASON}</Text>
        {blank('c')}
        {!isToday && <Text>Nothing finished yet today.</Text>}
        {isToday && last && <Text>{`Last turn  +${grouped(last.points)}: wrote ${short(last.written)}, ${last.split[0]}% counted. Re-reading took ${last.split[1]}%, storing ${last.split[2]}%.`}</Text>}
        {isToday && <Text>{`Today      wrote ${short(board.written)}: ${counted}% counted. Re-reading took ${reading}%, storing ${storing}%.`}</Text>}
        {blank('d')}
        {board.tips.length > 0 && <Box flexDirection="column"><Text>To score higher</Text>{board.tips.map(tip)}{blank('e')}</Box>}
        <Text>{WARNING}</Text>
        {blank('f')}
        {linesOf(board, columns).map((cells, i) => (
          <Text key={String(i)} wrap="truncate">{cells.map((cell, j) => <Text key={String(j)} bold={cell.bold}>{cell.text}</Text>)}</Text>
        ))}
      </Box>
    </Box>
  )
}
