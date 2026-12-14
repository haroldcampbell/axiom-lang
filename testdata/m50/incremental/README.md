# M50 incremental oracle fixture

This is an adapted copy of the M6.3 case 636 diamond. M50 retains the same
five-unit graph and edit order so cache-enabled and cache-disabled invocations
can be compared after each edit. The test-only negative control intentionally
models a key that omits the `left -> leaf` and `right -> leaf` interface read;
it never enables that unsafe key in the shipped compiler.
