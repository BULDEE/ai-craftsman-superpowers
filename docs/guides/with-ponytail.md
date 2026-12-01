# Running with Ponytail

Ponytail is a Claude Code plugin that pushes the model toward the smallest
change: reuse first, no abstraction nobody asked for. Craftsman enforces a
different floor: value objects, branded types, layer direction and a test per
new behavior. Both can be installed. Here is what is measured and what is not.

## What holds with both installed

The 23 blocking rules (8 in `rules/core.yml`, 15 in the packs) still refuse a
write. Ponytail registers no hook on Write, Edit or Bash, so the exit 2 stands
whatever its prompt says.

## What can pull the other way

Ponytail's rule "keep values in the form the platform already gives you"
points away from value objects and branded types. No hook stops that, because
those rules are doctrine or `warn` in Craftsman, not blocking. Inside existing
code the risk is low: Ponytail also says to keep the structure the codebase
already has. On new code it is real and not measured.

One direct clash: PHP004 (an injected `Clock`) against Ponytail's "standard
library first". The cost is one refused write, then a retry with the clock.

Both plugins also ask for a closing line on what was not verified, so the
session gets it twice.

## Cost

With both, a subagent starts with about 4,300 characters of injected context,
against about 1,450 with Craftsman alone. Across an orchestration of 490
subagents that is roughly 2.1 M characters against 0.7 M. Ponytail reads
`PONYTAIL_SUBAGENT_MATCHER` to choose which subagents get its text: narrow it
to the ones that write code.

## Known risk on the Ponytail side

Its band has open issues at the time of writing (#1416, #1310, #1433). Check
them before relying on it.

## Recommendation

Craftsman already carries a decision ladder with the same first rungs (does it
need to exist, reuse, standard library, installed dependency), kept below the
value-object and layer rules. Prefer it alone. Install both only if you accept
the cost above, and watch the first writes of new domain code.

The combination has not been benchmarked. A third arm, `craftsman+ponytail`,
in `benchmarks/outcome` is the only thing that would settle it with numbers.
