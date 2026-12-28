model AgentStatusData {
  running_text: Text?
  agents_text: Text?
  waiting_text: Text?
  separator: Text
}

model CurrentSessionData {
  icon: Text
  key: Text
  title: Text
  separator: Text
  state: Text
}

export view AgentStatusSummary(data: AgentStatusData) {
  <svg>
    <text>
      when let running = data.running_text {
        <tspan>{running}</tspan>
        when let _a = data.agents_text {
          <tspan>{data.separator}</tspan>
        } else {
          when let _w = data.waiting_text {
            <tspan>{data.separator}</tspan>
          }
        }
      }
      when let agents = data.agents_text {
        <tspan>{agents}</tspan>
        when let _w = data.waiting_text {
          <tspan>{data.separator}</tspan>
        }
      }
      when let waiting = data.waiting_text {
        <tspan>{waiting}</tspan>
      }
    </text>
  </svg>
}

export view CurrentSessionBadge(data: CurrentSessionData) {
  <svg>
    <text>{format("%s %s %s%s%s", data.icon, data.key, data.title, data.separator, data.state)}</text>
  </svg>
}
