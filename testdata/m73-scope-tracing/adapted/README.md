# M73 typed scope fixtures

Paths mirror the inputs under `testdata/`. In particular, the paths under
M59 and M67 use their package and read-only-slice adaptations as the starting
point. Keep those earlier inputs and their expected files intact.

M73 replaces text passed to authority APIs and entry requirements with enum
members. The M25 package and M59 launch fixture include the original manifests
and companion sources so each package can be staged as a unit. The M55 trace
expectation uses schema 3. Its original schema-2 expectation stays with M55.

The M29 process case, M31 process control and M55 callback probe build on
the copies under `m70-records-are-values/adapted/`. M29 keeps its writable
request. M31 and M55 share the captured counter through a slice.

The M66 copies use the same case numbers under `m66-scope-event-handlers/`.
Named slices use the common scope type. The zero event has an empty scope,
and a selected capability check delivers one additional result. The original
6602 program still builds unchanged in the M73 selection test.
