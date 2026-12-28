# Mountain Dojo, 2026-12-28

Local branch `codex/grand-line-art-pass`, base `d4c4b2ade13459d0b2bde50b62d23afe1f460cd7`. Includes the local changes described in `GRAND_LINE_ART_HANDOFF_2026-12-28.md` and `PROGRESSION_HANDOFF_2026-12-28.md`. No deployment, push, dependency, SwiftData schema change or new network access.

## Standard experience

- The standard appearance follows the system light or dark setting. Maple branches and a cloud valley frame the screen. The Today card brings the existing level and XP beside the daily coach. The Dojo links directly to reactions and goals. Achievements uses the existing 140 awards and 11 weekly goals.
- Kohaku is an original fox with 12 poses and three extra frames for blinks and greetings. Tap the companion in the Dojo to wave. Reduce Motion and the app preference leave a still pose. The gallery is a preview. It never changes live state or history. Fasting, water pace and the weekly training count choose their own illustrations. The timer, quick amounts, workout controls and progress rules retain their existing behavior.
- Setup starts with Kohaku. Settings > Look > Mascot > Variant also offers both ninjas. The legacy `ninja_male` value covered both the old default and a deliberate selection. Both display Kohaku until an explicit selection is made. The computed `dojoCompanion` leaves stored data untouched on read. Choosing the male ninja in setup or Settings saves the original variant plus the `mascot.explicitNinja` marker in existing profile metadata. A female ninja selection is preserved. Disabling the mascot hides the companion on the new iPhone surfaces.
- The shared sprite sheet supplies the iPhone, Watch, Home Screen widget and complication. The existing app group snapshot still contains the resolved state separately from the asset identifier. Only the phone needs scenery and inventory art. Private Grand Line files remain separate. No imports are needed for Mountain Dojo.

## Changes

- Standard appearance and shared panels in `Components/Theme.swift` and `Components/DojoComponents.swift`. New `Modules/Character/Kohaku.swift` plus changes in `MascotView.swift`, `CharacterView.swift` and `MascotVariantPickerView.swift`.
- `Models/UserProfile.swift`, `Models/CharacterStateLog.swift`, `Services/ProfileService.swift`, `Views/OnboardingView.swift`, `Views/Settings/SettingsCoachingSections.swift`, `Views/TodayView.swift`, `Views/RootView.swift`.
- `Modules/Engagement/Views/` changes in `AchievementsView.swift`, `DailyWorkoutCard.swift`, `PrescribedWorkoutCard.swift` and `MilestoneCelebrationSheet.swift`. Updated `FastingView.swift`, `HydrationView.swift` and `TrainingHubView.swift` in their modules.
- `PersonalOptimizationWatch/Views/IdleHomeWatchView.swift`, `PersonalOptimizationWatchComplications/MascotComplication.swift`, `PersonalOptimizationLiveActivity/MascotHomeWidget.swift`, `project.yml` and `PersonalOptimization.xcodeproj/project.pbxproj`. XcodeGen includes the shared catalog through each target’s sources.
- `PersonalOptimizationTests/Modules/MascotVariantTests.swift` and `PersonalOptimizationUITests/PersonalOptimizationSmokeTests.swift` cover the atlas, profile choices, reaction preview and a five-tab walkthrough. The local review file is outside the repo.

## Verification

- The checked-in project built for testing and for unsigned arm64 simulator Release with Xcode 27.2. XcodeGen in an isolated copy confirmed identical target membership for the new renderer and shared catalog. Asset inspection found Kohaku and both ninja sets in all four Debug and Release products. Only the phone included the two extra sheets. No private pack folder, visitor assets or developer key file was present in Release.
- All 1,509 unit tests passed. Ten distinct UI tests passed across 11 executions. The five-tab Dojo walkthrough passed on iPhone 17 Pro in light mode and iPhone 17e in dark mode, both iOS 26.5. The 17 Pro also passed the existing companion preview, first setup with the female ninja, suggested lift preview, water quick log, workout completion and rest day tests. All three Grand Line tests passed on the 17e, including switching back to standard and following a weekly water goal. The simulator used its fallback Grand Line art.
- Checked eight before and after screens and eight dark captures. The first pass exposed a floating training pose, a repeated mountain horizon and weak contrast on prominent controls at night. Final screenshots confirmed the fixes. Today also fit Accessibility Medium with the header illustration hidden. The offline review loaded in WebKit and its navigation, pose selector and greeting script passed a separate local check.
- Schema parity, 32 opaque app icons, staged and working-tree whitespace and the repository warning gate passed. The gate excludes the existing App Intents metadata message and the onboarding keyboard frame notice. No unresolved failures in this scope.

## Reproduce

```sh
bash scripts/check_schema_parity.sh
bash scripts/check_assets.sh
git diff --check
xcodebuild build-for-testing -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -parallel-testing-enabled NO
xcodebuild test-without-building -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -parallel-testing-enabled NO \
  -only-testing:PersonalOptimizationTests \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testDojoCompanionAcrossStandardTabs \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testMascotPreviewsDoNotChangeLiveStateOrEarnWorkoutCredit \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testFirstLaunchQuickProfileSetsTodaysWorkoutGoal \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testQuickWaterLogShowsConfirmation \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testTodayCoachCanStartAndSaveWorkoutWithoutSetup \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/testTodayRestDayDoesNotStartWorkout \
  -only-testing:PersonalOptimizationUITests/PersonalOptimizationSmokeTests/test_suggestedLiftOpensFromToday \
  -only-testing:PersonalOptimizationUITests/GrandLineSkinUITests
xcodebuild build -project PersonalOptimization.xcodeproj -scheme PersonalOptimization \
  -configuration Release -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES ARCHS=arm64 -jobs 4
```

## Device review

Open `~/Downloads/Dojo-Preview.html` for the offline comparison. On hardware, check the home widget after a refresh, the Watch and complication after a phone snapshot, and greeting timing with Reduce Motion on and off. The physical devices, iPhone Duo and unrelated UI flows are outside this simulator check.

## Original artwork and generation prompts

Built-in ImageGen, three original PNGs, no external model or fallback. Each imageset includes its catalog Contents.json. Source pixels are unchanged. The generated fox has a single stretching training pose and three poses in the second row. The renderer uses the 15 actual regions, including all 12 states, instead of assuming a uniform grid.

### PersonalOptimization/MascotAssets.xcassets/Kohaku.imageset/Kohaku.png

```text
Use case: stylized-concept
Create one square TRANSPARENT PNG sprite atlas, perfectly regular 4 columns by 4 rows. Exactly sixteen equally sized separate pixel game sprites, one fully visible mascot in each invisible equal square cell. Cell centers at 12.5%,37.5%,62.5%,87.5% both axes. Leave CLEAR TRANSPARENT margins between characters. Feet aligned within cells. No labels, text, lines, ground, shadows, grid, decoration or backgrounds.
Character: a new original little mountain fox kit named Kohaku, adorable, clever and determined. Bright persimmon orange fur, two large pointy dark brown tipped upright triangular ears with pink inside, broad creamy white cheek ruff and bib, very fluffy large single curled tail on the viewer's right with an ivory tip; big glossy dark eyes, tiny nose. It wears a short rich deep jade teal scarf knotted to the side with a tiny round golden bell. No other clothing. Consistent on-model character, facing slightly toward the left, huge head small body with visible paws. Outstanding detailed hand-crafted 16-bit RPG pixel art, about 48x48 sprite resolution per character rendered large, crisp dark aubergine stepped outline, deliberate pixel clusters, a few golden highlights. Strong silhouette, no smooth illustrations, no gradients or blur. Character must be charming, collectible and read clearly when tiny.
Exact sequence, left to right:
ROW 1: seated alert looking forward arms down smiling, same seated with eyes closed blinking, same seated with one paw lifted greeting, same with waving paw up eyes closed smiling.
ROW 2: in determined training stance wearing a little white sweatband, stretching front paws forward, sitting relaxed with steaming teacup, sleeping curled up with tail as pillow.
ROW 3: thirsty panting little tongue and a blue sweat drop, waiting patiently with a small hourglass, alert with wide eyes and perked ears, looking down sad drooping ears.
ROW 4: standing proudly chest puffed out, happy hop with raised paws and a couple tiny gold sparkles, celebrating holding a tiny gold trophy, trotting back happily with ears swept back.
Keep exactly 4 per row across four rows; invisible cell boundaries; no cutoffs. Transparent background.
```

### PersonalOptimization/Assets.xcassets/DojoLandscape.imageset/DojoLandscape.png

```text
Use case: stylized-concept
Asset type: native app background texture, landscape sprite atlas. Create a single full-bleed 3:2 landscape PNG. Exactly TWO panoramic background paintings stacked vertically, separated precisely at y=50%. The top half is a complete 3:1 wide day panorama, the bottom half its matching 3:1 night palette version. Absolutely no gaps, borders, black bars, panel outlines, text or characters.
Art direction: A beautiful Japanese mountain dojo on an alpine ridge high above a cloud ocean, exquisite crafted authentic 16-bit pixel art, gorgeous like an artisan side scrolling RPG world. Old Japanese woodblock print composition translated to sharply clustered pixel art. Large stepped pixel silhouettes, confident color shapes, no blur or painted brushstrokes. Landscape viewed looking out from a quiet training veranda. In EACH panel a perfectly horizontal timber veranda FLOOR occupies bottom 16%, large single flat traversable platform for a character that I will add later. No railings across the front, clear open center foreground all the way across. Middle distance layers of atmospheric jagged pine-covered mountains and curling mist lit from behind. A single sculptural red lacquer torii gate on a rocky outcrop at 64% across, a tiny traditional temple in the distance, small worship lanterns on far right, crimson maple branches entering from upper right edge, dark pine boughs on left. An iconic pale circular sun at 42% across. Each scene reads clearly at small scale. Concentrate key detail from 35 to 70 percent across. Left third especially calm. No people, no critters, no UI.
Top landscape: luminous early morning, pale apricot pink-gold sky and sun, hazy layers of blue-teal mountains, pine green, vermilion shrine gate, light catching the cedar boards, warm maple leaves.
Lower landscape: the exact same place in magical deep indigo and peacock-blue twilight under sparse tiny stars, full moon in place of sun, glowing golden shrine lights, red autumn foliage, blue and purple-shaded veranda. Each landscape is half the image. No labels, no watermark, no interface.
```

### PersonalOptimization/Assets.xcassets/DojoItems.imageset/DojoItems.png

```text
Generate the production transparent inventory sprite sheet for an ORIGINAL cozy Japanese mountain training dojo pixel art fitness app. Square format, exactly 4 rows and 4 columns of 16 equal cells. ONE isolated object centered within each cell, with generous empty transparent padding of 18% on all sides of each icon. No grid lines, no letters, no numbers, no text, no backgrounds or scenery, no sparkles around the items. One cohesive set of detailed beautiful crisp pixel art icons, bold stair stepped intentional chunks as if on a 32px grid scaled with nearest neighbor, dark plum outlines, rich warm gold trim and top left highlights, luminous cel shading, deep warm shadows, saturated, readable at tiny scale like premium 16bit cozy RPG inventory items. Row one, left to right: a violet closed study journal with a gold bookmark; a pair of dark jade dumbbells with gold accents; white triangular onigiri rice ball with a strip of dark green seaweed and red pickled plum; a cream rolled and partly open trail map with red path. Row two: a round glass alchemy vial of glowing cyan elixir with cork stopper; a gold trophy cup with red ribbons; a single chunky dark steel settings gear with a brass center; a sky blue water bottle with indigo lid. Row three: small wooden hourglass filled with gold sand; green glazed matcha teacup hot with a wisp of steam; folded white martial arts gi with black belt; a golden round medal with red neck ribbon. Row four: red heart with golden light reflection; pink blooming lotus flower with green leaves; a mountain peak with snowy cap with red flag at summit; a red and golden paper lantern. Simple silhouettes. Exact even grid, fully visible isolated on transparent background. No realistic gradients, no humans or characters.
```
