import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// Draws a lane's segments in one `Canvas`. Every status has its own pattern as well as its tone, so the lane does
/// not rely on colour: ok is a tinted fill, warning a tinted fill with hatching, critical a solid fill, unknown a
/// dashed outline and suppressed a plain outline.
struct LaneCanvas: View {
  let segments: [LaneSegment]
  let window: DateInterval
  /// The scrub cursor, drawn as a 1 pt rule.
  let scrub: Date?

  var body: some View {
    let segments = segments
    let start = window.start.timeIntervalSince1970
    let span = window.duration
    let cursor = scrub?.timeIntervalSince1970
    Canvas(rendersAsynchronously: false) { context, size in
      guard span > 0 else { return }
      for segment in segments {
        let x0 = (segment.start - start) / span * size.width
        let x1 = (segment.end - start) / span * size.width
        let rect = CGRect(x: x0, y: 0, width: max(x1 - x0, 1), height: size.height)
        Self.draw(segment.status, in: rect, context: &context)
      }
      if let cursor {
        let x = (cursor - start) / span * size.width
        context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(.primary))
      }
    }
    .accessibilityHidden(true)
  }

  /// Fills `rect` with the pattern and tone of `status`.
  static func draw(_ status: TargetStatus, in rect: CGRect, context: inout GraphicsContext) {
    let presentation = StatusTables.targetStatus(.known(status))
    let tone = presentation.tone
    let inset = Path(rect.insetBy(dx: 0.5, dy: 0.5))
    switch status {
    case .ok:
      context.fill(Path(rect), with: .color(tone.background))
    case .warning:
      context.fill(Path(rect), with: .color(tone.background))
      hatch(rect, color: tone.foreground, context: &context)
    case .critical:
      context.fill(Path(rect), with: .color(tone.foreground))
    case .unknown:
      context.stroke(inset, with: .color(tone.border), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
    case .suppressed:
      context.stroke(inset, with: .color(tone.border), lineWidth: 1)
    }
  }

  /// Diagonal hatching clipped to `rect`.
  static func hatch(_ rect: CGRect, color: Color, context: inout GraphicsContext) {
    var hatched = context
    hatched.clip(to: Path(rect))
    var lines = Path()
    let step: CGFloat = 6
    var x = rect.minX - rect.height
    while x < rect.maxX {
      lines.move(to: CGPoint(x: x, y: rect.maxY))
      lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
      x += step
    }
    hatched.stroke(lines, with: .color(color), lineWidth: 1)
  }
}
