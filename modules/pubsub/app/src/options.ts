// The bus's numeric options: a count is the digits of a nonnegative integer
// and nothing else — no sign, no fraction, no exponent, no radix prefix, no
// surrounding space, and nothing past the safe integers.
import { InvalidArgumentError } from 'commander'

const refusal = 'must be a nonnegative integer'

export const count = (value: string): number => {
  // the digits first: Number() takes '', '0x10', '1e3' and ' 1' as numbers
  if (!/^[0-9]+$/.test(value)) throw new InvalidArgumentError(refusal)
  const parsed = Number(value)
  if (!Number.isSafeInteger(parsed)) throw new InvalidArgumentError(refusal)

  return parsed
}
