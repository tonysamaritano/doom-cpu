"""Compare native single-player commands against input grouped by tic number."""

from collections import deque
from random import Random
import subprocess
import sys


binary, frequency = sys.argv[1:]
hz = int(frequency)
rate = 35
mask = (1 << 64) - 1
fire, use, forward, pause = 1, 2, 4, 8
script = [frequency]
expected = []


def cutoff(tic):
    return (tic * hz + rate - 1) // rate


class Oracle:
    """Use unbounded time and each sample's first eligible command."""

    drops = stale = losses = 0

    def start(self, epoch, keys, events):
        self.epoch = epoch
        self.tic = 0
        self.keys = keys
        self.delivered = keys & pause
        self.pending = deque()
        script.append(f"R {epoch} {keys}")
        self.enqueue(events)

    def enqueue(self, events):
        for at, level in events:
            self.pending.append(((at - 1) * rate // hz + 1, level))
            script.append(f"E {(self.epoch + at) & mask} {level}")

    def fold(self, through):
        while self.pending and self.pending[0][0] <= through:
            _, self.keys = self.pending.popleft()
            self.stale += 1

    def command(self):
        self.tic += 1
        touched = set()
        while self.pending and self.pending[0][0] <= self.tic:
            first, level = self.pending[0]
            changes = {key for key in (fire, use, forward, pause) if key & (level ^ self.keys)}
            if touched & changes:
                if self.tic - first >= 3:
                    self.losses += 1
                    self.fold(self.tic)
                break
            touched.update(changes)
            _, self.keys = self.pending.popleft()

        buttons = self.keys & (fire | use)
        if self.keys & ~self.delivered & pause:
            buttons = 129
        self.delivered = self.keys
        return f"{25 if self.keys & forward else 0}/{buttons}"

    def poll(self, name, now):
        script.append(f"P {(self.epoch + now) & mask} 0")
        newest = now * rate // hz
        if newest - self.tic > 8:
            self.drops += newest - self.tic - 1
            self.tic = newest - 1
            self.fold(self.tic)
        commands = [self.command() for _ in range(newest - self.tic)]
        totals = f"| {self.drops} {self.stale} {self.losses} {len(self.pending)}"
        expected.append((name, now, " ".join([*commands, totals])))


model = Oracle()


def case(name, events, polls, held=0):
    model.start(0, held, events)
    for tic in polls:
        model.poll(name, cutoff(tic))


one = cutoff(1)
tap = [(1, fire), (2, 0)]
third = [(cutoff(2) + 1, fire), (cutoff(3), 0)]
case("tap", tap, [1, 2, 3])
case("two taps", tap + [(3, fire), (4, 0)], [5])
case("overload", [(i, i % 2) for i in range(1, 7)], [5])
case("release chord", [(1, forward | use | fire), (one + 1, 0)], [3])
case("inclusive", [(one, fire), (one + 1, 0)], [3])
case("next tic", [(one + 1, fire), (cutoff(2), 0)], [3])
case("pause", [(1, pause), (2, 0)], [3])
case("pause held on entry", [(one + 1, 0), (cutoff(2) + 1, pause)], [1, 2, 3], held=pause)
case("switch", [(1, use), (cutoff(2), fire), (cutoff(3), 0)], [3])
case("overlap", [(1, use), (cutoff(2), use | fire), (cutoff(3), 0)], [3])
case("moving backlog", tap + [(cutoff(i) + 5, i % 2) for i in range(1, 9)], range(1, 12))
for stall in (6, 8, 9, 40):
    case(f"stall {stall}", third, [stall])
case("stale release", [(cutoff(40), 0)], [1, 41], held=fire)
case("deferred release", tap, [1, 41])
for n in (40, 9 + rate * 60 * 60 * 48):
    case("last omitted tap", [(cutoff(n - 2) + 1, fire), (cutoff(n - 1), 0)], [n])
    case("newest tap", [(cutoff(n - 1) + 1, fire), (cutoff(n), 0)], [n, n + 1])

# Restart with a held key and a queued release from the previous level.
model.start(0, 0, [(1, forward), (cutoff(2), 0)])
model.poll("before restart", one)
model.start(one, forward, [])
model.poll("held through restart", one)

# A valid gap between polls can leave earlier deferral cutoffs too old
# for modular comparison. Only expose the new samples after the first poll.
model.start(0, 0, [])
model.poll("before long gap", cutoff(3))
last = (cutoff(3) + (1 << 63) - 1) * rate // hz
model.enqueue([(cutoff(last) - 1, fire), (cutoff(last), 0)])
model.poll("half-range tap", cutoff(last))
model.poll("half-range release", cutoff(last + 1))

# Reuse the same engine across epochs, including a held key and events still
# queued at restart. Cutoffs in the oracle never wrap. The C timer does.
for seed in range(1024):
    rng = Random(seed)
    for epoch in (rng.getrandbits(64), (1 << 32) - 100, (1 << 64) - 100):
        events = []
        keys = level = rng.randrange(8)
        at = 0
        for _ in range(rng.randrange(1, 31)):
            boundary = cutoff(rng.randrange(1, 32)) + rng.randint(-1, 1)
            at = max(at + 1, rng.choice([boundary, at + rng.randint(1, one)]))
            level ^= rng.randrange(1, 8)
            events.append((at, level))
        model.start(epoch, keys, events)
        tic = 0
        while tic < 30:
            tic += rng.choice([1, 1, 1, 2, 3, 6, 8, 9, 40])
            model.poll(f"seed {seed} epoch {epoch}", cutoff(tic) + rng.randint(-1, 1))

result = subprocess.run(
    [binary],
    input="\n".join(script) + "\n",
    stdout=subprocess.PIPE,
    text=True,
    check=True,
    timeout=30,
)
for (name, now, want), got in zip(expected, result.stdout.splitlines(), strict=True):
    if got != want:
        sys.exit(f"{name} at {now} ticks expected {want!r}, got {got!r}")
print(f"Matched {len(expected)} command batches across restarts and timer wrap")
