model SparkPoint {
  id: Id
  x: Number
  y: Number
  radius: Number
}

model ActivityFrame {
  label: Text
  path: Text
  points: List<SparkPoint>
}

<defs>
  <clipPath id="plot-clip">
    <rect x={2} y={2} width={28} height={12} />
  </clipPath>
  <circle id="node" cx={0} cy={0} r={2} />
</defs>

export component ActivityStrip(frame: ActivityFrame) {
  <g direction="row" gap={1}>
    <svg width={4} height={1} viewBox="0 0 32 16" fallback={frame.label}>
      <rect x={0} y={0} width={32} height={16} stroke={theme.border} rx={3} />
      <g clip-path="url(#plot-clip)">
        <path d={frame.path} stroke={theme.accent} stroke-width={1.5} opacity={0.95} />
        for point in frame.points key point.id {
          <circle cx={point.x} cy={point.y} r={point.radius} fill={theme.success} opacity={0.9} />
        }
      </g>
    </svg>
    <text fill={theme.muted}>{frame.label}</text>
  </g>
}
