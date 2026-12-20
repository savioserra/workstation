// One pane's collector: what this adapter does about the pane's pipe, from
// what it recorded for that pane and what the server reports.
// | recorded | piped | action |
// | --- | --- | --- |
// | this generation | yes | skip: the collector is in place |
// | this generation | no | pipe: the pipe went away under us |
// | an earlier generation | either | pipe: this generation replaces it |
// | none | yes | skip, unless the earlier bridge's own, which is adopted |
// | none | no | pipe |

export type CollectorAction = 'skip' | 'pipe'

export type Collector = {
  // the generation this adapter recorded as having piped the pane, or none
  recorded: string | null
  // this adapter's own generation
  generation: string
  // the server's `#{pane_pipe}`
  piped: boolean
  // the earlier bridge's collector for this pane; the caller only looks where
  // the answer can change the action
  oldCollector: boolean
}

export const collectorAction = ({ recorded, generation, piped, oldCollector }: Collector): CollectorAction => {
  // this generation's own collector: in place, or gone with the pipe a server
  // restart or another `pipe-pane` closed, which this pass opens again
  if (recorded === generation) return piped ? 'skip' : 'pipe'
  // a pipe this adapter never recorded belongs to another program and is left
  // alone; the earlier bridge's own writes nowhere and is taken over
  if (piped && recorded === null && !oldCollector) return 'skip'

  return 'pipe'
}
