"use strict";

function eventIndex(channel, tick) {
  let left = 0, right = channel.events.length;
  while (left < right) {
    const middle = Math.floor((left + right) / 2);
    if (channel.events[middle][0] <= tick) left = middle + 1;
    else right = middle;
  }
  return left - 1;
}

function sample(channel, tick) {
  return channel.events[eventIndex(channel, tick)]?.[1] ?? "x".repeat(channel.width);
}

function traceTick(shot, localFrame) {
  if (shot.ticks) return shot.ticks[localFrame];
  return shot.from + Math.round((shot.to - shot.from) * localFrame / Math.max(1, shot.frames - 1));
}

function shotTimeline(edit) {
  const starts = [];
  let count = 0;
  for (const shot of edit.shots) {
    starts.push(count);
    count += shot.frames;
  }
  return { starts, count };
}
