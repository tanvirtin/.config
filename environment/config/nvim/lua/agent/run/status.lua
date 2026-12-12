local status = {
  FINAL_RESULT_PROCESSED = 'Final result processed.',
  RETRY_WINS = 'Output not used as the final result - addressing tool retries from this round first.',
  OUTPUT_SKIPPED = 'Output tool not used - a final result was already processed.',
  OUTPUT_NOT_FINAL = 'Output tool processed, but its value will not be the final result of the agent run.',
  OUTPUT_EXECUTION_FAILED = 'Output tool not used - output function execution failed.',
  OUTPUT_VALIDATION_FAILED = 'Output tool not used - output failed validation.',
  TOOL_SKIPPED = 'Tool not executed - a final result was already processed.',
  DEFERRED_CLOSED = 'Tool call deferred - the run ended on a final result before its result was collected.',
}

return status
