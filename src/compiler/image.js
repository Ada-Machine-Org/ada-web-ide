// SPDX-License-Identifier: AGPL-3.0-or-later
import { planner } from './planner.js'
/** The fixed stack frames of the subprograms, [{ size, name }], largest first. See ada/build/images.ads, where also the images are made. */
export const stackFrames = elf => planner.exchange('frames', null, elf).value
