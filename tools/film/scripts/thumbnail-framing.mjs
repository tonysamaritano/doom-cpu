// The video thumbnail's framings of a die, shared by every shot that has to
// cut to or from it (die-side.mjs, thumbnail-dive.mjs). `right` is the
// thumbnail itself: the die face tipped toward the camera on the right third.
// The deeper marks dive into `target` (an anchor, usually the busiest gate).
import { depth } from "../director.mjs";

// Seconds into die-side.mjs at which the thumbnail still was taken (frame 30),
// and that shot's trace rate, so a clip starting on the thumbnail starts on
// the same switching.
export const THUMBNAIL_AT = 1.0,
  DIE_SIDE_SECONDS = 13;

export function thumbnailMarks(layout, target) {
  const at = (level, framing) => depth(layout, target, level, framing);
  return {
    right: at("die", { azimuth: -32, elevation: 62, screen: 0.38 }),
    left: at("die", { azimuth: 32, elevation: 62, screen: -0.38 }),
    block: at("block", { azimuth: -8, elevation: 60, screen: 0.15 }),
    cell: at("cell", { azimuth: 0, elevation: 50, screen: 0 }),
    transistor: at("transistor", { azimuth: 5, elevation: 62, screen: 0 }),
  };
}
