<!--
SPDX-FileCopyrightText: 2025 James Harton

SPDX-License-Identifier: Apache-2.0
-->

# Change Log

All notable changes to this project will be documented in this file.
See [Conventional Commits](Https://conventionalcommits.org) for commit guidelines.

<!-- changelog -->

## [v0.6.2](https://github.com/beam-bots/bb_kino/compare/v0.6.1...v0.6.2) (2026-12-09)




### Bug Fixes:

* skip command categories when discovering a robot's commands (#206) by James Harton

* publish simulated joint positions on each joint's own topic so mimic joints follow (#205) by James Harton

## [v0.6.1](https://github.com/beam-bots/bb_kino/compare/v0.6.0...v0.6.1) (2026-12-08)




### Improvements:

* draw `Polygon` annotations, holes and all (#203) by James Harton

## [v0.6.0](https://github.com/beam-bots/bb_kino/compare/v0.5.0...v0.6.0) (2026-12-03)
### Breaking Changes:

* preview cameras over WebRTC with annotations (#196) by James Harton



## [v0.5.0](https://github.com/beam-bots/bb_kino/compare/v0.4.5...v0.5.0) (2026-11-19)




### Features:

* Discover and preview robot cameras in Livebook (#186) by James Harton

## [v0.4.5](https://github.com/beam-bots/bb_kino/compare/v0.4.4...v0.4.5) (2026-10-14)




### Improvements:

* drop actuator exit catches that `bb` now returns as errors (#160) by James Harton

## [v0.4.4](https://github.com/beam-bots/bb_kino/compare/v0.4.3...v0.4.4) (2026-09-12)




### Improvements:

* cancel any running command, not just ones the widget started (#142) by James Harton

## [v0.4.3](https://github.com/beam-bots/bb_kino/compare/v0.4.2...v0.4.3) (2026-08-27)




### Bug Fixes:

* refuse an unknown atom parameter value instead of dying on it (#130) by James Harton

* render unit-typed parameters as magnitudes in the parameters widget (#127) by James Harton

## [v0.4.2](https://github.com/beam-bots/bb_kino/compare/v0.4.1...v0.4.2) (2026-08-23)




### Bug Fixes:

* send multi-degree-of-freedom joint configurations as a pose (#125) by James Harton



## [v0.4.1](https://github.com/beam-bots/bb_kino/compare/v0.4.0...v0.4.1) (2026-08-22)




### Improvements:

* tell the user when a joint refuses a slider command (#121) by James Harton

## [v0.4.0](https://github.com/beam-bots/bb_kino/compare/v0.3.8...v0.4.0) (2026-08-04)
### Breaking Changes:

* follow the `positions` to `configurations` rename in core (#111) by James Harton



## [v0.3.8](https://github.com/beam-bots/bb_kino/compare/v0.3.7...v0.3.8) (2026-07-24)




### Bug Fixes:

* correct project metadata and dependency docs (#99) by James Harton

## [v0.3.7](https://github.com/beam-bots/bb_kino/compare/v0.3.6...v0.3.7) (2026-06-27)




### Bug Fixes:

* accumulate and throttle joint updates in the 3D view and sliders (#79) by James Harton

## [v0.3.6](https://github.com/beam-bots/bb_kino/compare/v0.3.5...v0.3.6) (2026-06-27)




### Bug Fixes:

* don't time out continuous commands; add cancel control (#78) by James Harton

## [v0.3.5](https://github.com/beam-bots/bb_kino/compare/v0.3.4...v0.3.5) (2026-06-06)




### Improvements:

* throttle event stream rendering under high-rate traffic (#59) by James Harton

## [v0.3.4](https://github.com/beam-bots/bb_kino/compare/v0.3.3...v0.3.4) (2026-05-17)




### Improvements:

* display event-stream timestamps from `BB.Message.wall_time` (#39) by James Harton

## [v0.3.3](https://github.com/beam-bots/bb_kino/compare/v0.3.2...v0.3.3) (2026-01-18)



### Documentation

* add Diataxis-structured documentation (#16) by James Harton

## [v0.3.2](https://github.com/beam-bots/bb_kino/compare/v0.3.1...v0.3.2) (2026-01-11)




### Bug Fixes:

* filter out omitted bridges in simulation mode by James Harton

## [v0.3.1](https://github.com/beam-bots/bb_kino/compare/v0.3.0...v0.3.1) (2026-01-09)




### Bug Fixes:

* use BB.Actuator.set_position! for direct actuator commands by James Harton

## [v0.3.0](https://github.com/beam-bots/bb_kino/compare/v0.2.0...v0.3.0) (2026-01-04)
### Breaking Changes:

* update command handlers to new GenServer-based API (#9) by James Harton



### Features:

* add Parameters widget for viewing and editing robot parameters (#2) by James Harton

### Bug Fixes:

* colour serialisation by James Harton

### Improvements:

* enhance command and joint control widgets (#1) by James Harton

## [v0.2.0](https://github.com/beam-bots/bb_kino/compare/v0.1.0...v0.2.0) (2025-12-14)




### Features:

* add Kino widgets for BB robot control in Livebook by James Harton


