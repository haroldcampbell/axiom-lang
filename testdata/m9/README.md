# M9–M12 semantic tooling fixtures

`base/` is the public-safe quote package used by the semantic snapshot,
reviewed identity, semantic diff, and declaration-freeze verifiers. The
verification scripts stage all edits in task-owned scratch directories and
leave this source fixture unchanged.
