// #3818 R1 — PC rich text editor upload overlay bounds geometry (node --test).
import test from 'node:test'
import assert from 'node:assert/strict'
import { computeOverlayBounds } from '../src/utils/richTextEditor.js'

const bit = (v) => (v ? '1' : '0')

const rect = (top, left, right, bottom) => ({ top, left, right, bottom })

function covers(bounds, target, container) {
  if (!bounds) return false
  const top = container.top + bounds.top
  const left = container.left + bounds.left
  const right = left + bounds.width
  const bottom = top + bounds.height
  return top <= target.top && left <= target.left && right >= target.right && bottom >= target.bottom
}

test('R1 overlay bounds union covers overflowing editor bottom', () => {
  const container = rect(0, 0, 800, 420)
  const toolbar = rect(0, 0, 800, 42)
  const editor = rect(42, 0, 800, 462)
  const bounds = computeOverlayBounds(container, editor, toolbar)
  const expected = bounds
    && bounds.top === 0
    && bounds.left === 0
    && bounds.width === 800
    && bounds.height === 462
  console.log(`RT3818_OVERLAY_COVERS_OVERFLOW_EDITOR=${bit(expected)}`)
  assert.equal(expected, true, 'bounds must cover the overflowing editor (height 462)')
  assert.equal(covers(bounds, editor, container), true)
  assert.equal(covers(bounds, toolbar, container), true)
})

test('R1 overlay bounds union handles negative offsets and partial rectangles', () => {
  const container = rect(100, 50, 900, 520)
  const toolbar = rect(90, 40, 900, 132)
  const editor = rect(132, 58, 900, 562)
  const bounds = computeOverlayBounds(container, editor, toolbar)
  const valid = bounds
    && bounds.top === -10
    && bounds.left === -10
    && bounds.width === 860
    && bounds.height === 472
  console.log(`RT3818_OVERLAY_UNION_BOUNDS=${bit(valid)}`)
  assert.equal(valid, true, 'union must cover negative toolbar offsets and editor overflow')
  assert.equal(covers(bounds, toolbar, container), true)
  assert.equal(covers(bounds, editor, container), true)
})

test('R1 overlay bounds null fallback for missing rectangles', () => {
  const container = rect(0, 0, 800, 420)
  const editor = rect(42, 0, 800, 462)
  const nullContainer = computeOverlayBounds(null, editor)
  const nullEditor = computeOverlayBounds(container, null)
  const ok = nullContainer === null && nullEditor === null
  console.log(`RT3818_OVERLAY_NULL_FALLBACK=${bit(ok)}`)
  assert.equal(ok, true, 'missing container/editor rect must fall back to null')
})

test('R1 negative: legacy container-only bounds miss overflowing editor bottom', () => {
  const container = rect(0, 0, 800, 420)
  const editor = rect(42, 0, 800, 462)
  // Legacy behavior: overlay = inset:0 on the fixed-height container wrapper.
  const legacyBounds = { top: 0, left: 0, width: 800, height: 420 }
  const legacyBottom = container.top + legacyBounds.top + legacyBounds.height
  const gapDetected = legacyBottom < editor.bottom
    && !covers(legacyBounds, editor, container)
  const fixedBounds = computeOverlayBounds(container, editor, rect(0, 0, 800, 42))
  const fixedCovers = covers(fixedBounds, editor, container)
  const ok = gapDetected && fixedCovers
  console.log(`RT3818_NEGATIVE_CONTAINER_ONLY_GAP=${bit(ok)}`)
  assert.equal(ok, true, 'legacy container-only bounds must be detected as a gap; fixed bounds must cover')
})
