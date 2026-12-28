"""Keep solve times with their own SAT command, including short or empty passes."""

from check_ci import longest_solves

# The 4 s call can be closer to its limit than the 14 s call. A malformed
# timestamp must neither break the run nor shift the next command's number.
log = """\
[00000.000000] 1. Executing SAT pass
[00000.100000] [base case 1] Solving problem with 10 variables
[00014.100000] Base case proven
[00015.000000] [induction step 1] Solving problem with 20 variables
[00016.000000] Induction step proven
[00016.-00001] 2. Executing SAT pass
[00017.000000] 3. Executing SAT pass
[00018.000000] Solving problem with 30 variables
[00018.-00001] malformed stamp
[00022.000000] SAT proof finished
"""
assert longest_solves(log.splitlines()) == [14.0, 0.0, 4.0]
