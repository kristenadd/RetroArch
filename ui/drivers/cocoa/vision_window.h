/*  RetroArch - A frontend for libretro.
 *
 *  RetroArch is free software: you can redistribute it and/or modify it under the terms
 *  of the GNU General Public License as published by the Free Software Found-
 *  ation, either version 3 of the License, or (at your option) any later version.
 *
 *  RetroArch is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
 *  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
 *  PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with RetroArch.
 *  If not, see <http://www.gnu.org/licenses/>.
 */

#ifndef COCOA_VISION_WINDOW_H
#define COCOA_VISION_WINDOW_H

#include <boolean.h>

/* visionOS: where a PlayStation VR2 Sense controller points on the
 * window (VisionAim.swift). Main thread only. */

#define RARCH_VISION_HAND_UNKNOWN 0
#define RARCH_VISION_HAND_LEFT    1
#define RARCH_VISION_HAND_RIGHT   2

void rarch_vision_aim_attach(void *ui_window);

/* A spatial controller's hand, RARCH_VISION_HAND_* */
int rarch_vision_spatial_hand(const void *controller);

/* Where the controller in @hand points, in the window's points; false
 * when it is not tracked. *on_window is false when it points past the
 * window. A hand not known yet stands in for the right one. */
bool rarch_vision_aim(int hand, float *x, float *y, bool *on_window);

/* The Sense gun's trigger and grip, INPUT_POINTER_LEFT and _RIGHT
 * (mfi_joypad.m) */
unsigned mfi_sense_gun_buttons(void);

#endif
