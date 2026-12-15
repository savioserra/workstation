// Subscription patterns: an exact type, a `prefix.*` wildcard, or `*`.
export const matches = (pattern: string, type: string): boolean => {
  if (pattern === '*' || pattern === type) return true

  return pattern.endsWith('.*') && type.startsWith(pattern.slice(0, -1))
}

export const matchesAny = (patterns: readonly string[], type: string): boolean =>
  patterns.some((pattern) => matches(pattern, type))
