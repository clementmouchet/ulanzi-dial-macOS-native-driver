# Dial OSS user guide

## Install

Dial OSS requires macOS 15 or later. Open **Apple menu → About This Mac** to check which installer you need. Use **Dial OSS (Apple silicon).dmg** for an Apple chip or **Dial OSS (Intel).dmg** for an Intel processor.

Open the matching disk image, drag **Dial OSS** into **Applications**, then open it there. Opening Settings automatically starts the bundled **Dial OSS Driver**. [Download instructions](../README.md#install-and-use)

If macOS blocks a copy you trust, use **Open Anyway** in **System Settings → Privacy & Security** after attempting to open it. [Apple’s Gatekeeper instructions](https://support.apple.com/en-us/102445)

## Pair and grant access

Quit Ulanzi Studio and turn on your D100H. Choose a connection for [your model](https://www.ulanzi.com/products/d100h-dial-creative-controller-i003).

- **USB (Dual-Mode)** — Connect the dial to your Mac with a USB data cable. Open Dial OSS and check for **USB** under **Driver Settings… → Ulanzi D100H → Connection**.
- **Bluetooth (both models)** — Unplug the USB cable on a Dual-Mode dial. Hold the underside device-switch button for about three seconds until the pairing indicator flashes. Select **UlanziDial** in **System Settings → Bluetooth**. Open Dial OSS and allow Bluetooth access for **Dial OSS Driver**.

Dial OSS automatically uses USB when the Dual-Mode dial responds over the cable. Unplug it to resume Bluetooth if the dial is paired with this Mac and Bluetooth is available. The Standard model uses Bluetooth even while charging over USB-C.

Follow the [Accessibility setup](#set-up-accessibility) to let the driver send your mapped actions.

When you upgrade from a version that ran the driver inside Settings, Dial OSS keeps your saved mappings and preferences, including your launch-at-login choice. macOS may ask for new Bluetooth and Accessibility permissions for **Dial OSS Driver**.

## Set up Accessibility

Dial OSS offers guided setup once when it detects that the running driver needs Accessibility. Choose **Request Access…**, then enable **Dial OSS Driver** in **System Settings → Privacy & Security → Accessibility**. Use **Open Accessibility…** to return to that pane.

If the driver is missing from the list, choose **Copy Driver Folder Path** in the setup sheet. In Accessibility, click **+**, press **Shift–Command–G**, and paste the path. Select **Dial OSS Driver**, click **Open**, then turn it on. If the sheet still shows that access is needed, choose **Relaunch After Enabling Access**. Click **Done** once access is enabled.

Choose **Set Up Later** to keep editing mappings and seeing live input. Open the guide again from **Set Up…** in the warning banner or **Driver Settings… → Set Up Accessibility…**. While Dial OSS Settings is active, controls light up without sending actions into the settings window.

## Map the controls

Use the **Control** picker at the top of the editor on the right to select a control from **Left Side**, **Top**, **Right Side**, or **Dial**. In **Diagram**, select a button or the dial directly, or choose **Left** or **Right** in the **Turn** and **Press and Turn** rows. **List** shows all 12 controls and their current assignments in the same four groups.

![In the Premiere Pro profile, the inspector shows a clockwise turn mapped to Right Arrow to advance one frame.](../site/images/dial-oss-settings.png)

| Action | How to set it |
| --- | --- |
| Keyboard Shortcut | Record a chord, toggle modifiers individually, or pick a special key from the keyboard menu. A shortcut starts sending events after you assign its key. |
| Scroll | Choose a direction and the number of lines per activation. |
| Smooth Scroll | Choose a direction and the pixel distance per dial step. |
| Mouse Click | Click at the pointer, send a double or triple click, or toggle a left or right button lock. |
| System Control | [Browse built-in macOS actions](#use-system-controls) for Spaces, window tiling, screenshots, media, and more. |
| Type Text | Enter the text to send to the focused field. |
| Open Application | Choose an installed `.app` bundle. |
| Open Website | Enter an HTTP or HTTPS address. |
| Modifier Keys | Choose modifiers to hold with a top or side button, or tap with a dial input or macro step. |
| Switch Profile | Cycle profiles for the current app, select a named profile, or resume automatic selection. |
| Run Macro | Choose a macro created in **Macros…**. |
| None | Leave the control unassigned. |

**All Applications** applies when the foreground app has no override. By default, **Turn Counterclockwise** scrolls up and **Turn Clockwise** scrolls down. Choose **Restore Default** to reset one fallback mapping.

Choose **Preview** beside **Diagram** to see the current profile’s physical button assignments around the D100H. Wheel mappings, combinations, and configured button triggers appear below the same diagram. Scroll the lists to see Virtual Shuttle zones and configured transitions. Select a row to highlight its controls on the device. Live input highlights the controls the D100H reports.

![The Premiere Pro Preview shows button descriptions around the dial, with wheel mappings and combinations below.](../site/images/dial-oss-profile-preview.png)

Add a **Description** to show it alongside the action in List. Use the modifier buttons on a click or scroll mapping to send that action with Control, Option, Shift, or Command. Use **Repetition** on a physical button to hold a shortcut until release, pick a repeat rate, or enter a custom interval. The D100H reports the dial click when you release it. Use a top or side button for an action that should stay held.

For a top or side button, use **Trigger** to choose **Press**, **Double Press**, **Long Press**, **Hold and Turn Counterclockwise**, or **Hold and Turn Clockwise**. Set the action for each gesture separately.

### Use system controls

Choose **System Control → Windows and Desktop** for **Switch Space Left** or **Switch Space Right**. These actions use Control–Left Arrow and Control–Right Arrow. Enable **Move left a space** and **Move right a space** in **System Settings → Keyboard → Keyboard Shortcuts → Mission Control** if needed. [Apple’s Spaces guide](https://support.apple.com/en-sg/guide/mac-help/-mh14112/mac)

Use **Window Tiling** to fill, center, tile, arrange, or restore windows. **System Tools** includes Spotlight, Control Center, and screenshots. **Accessibility** includes keyboard focus and input source switching. The shortcut-based actions use macOS’s standard bindings. [Apple’s keyboard shortcuts](https://support.apple.com/en-us/102650)

## Smooth scrolling

Select one of the four dial turn controls and choose **Smooth Scroll**. Set a direction and pixels per step. Turning quickly combines nearby steps. When you stop turning, the queued motion eases to a stop. Set both directions independently for the type of scrolling you need.

## Profiles

The sidebar shows **All Applications** first, then groups profiles A–Z by name. Names that begin with a number or fall outside A–Z appear under **#**.

Shift-click to select a range of profiles, or Command-click to add or remove individual profiles from the selection. With the sidebar focused, press **Command–Delete** to delete the selection. For a multi-profile selection, right-click a selected row and choose **Delete Selected Profiles**. **Command–Z** restores the deleted profiles together.

Click **+** next to **Profiles** and choose an application. Choose the same app again to add another profile, or use **Add Another Profile for** in a profile’s context menu. **Duplicate** creates a copy of its current mappings. Profiles inherit unedited mappings from **All Applications**. Select **Unassigned** to leave a control empty for one profile, or choose **Use All Applications** to restore inheritance.

The profile you’re editing appears below **Ulanzi D100H** on the left of the Settings header. On the right, **Active App** appears below connection status and shows the icon and name of the last app you used outside Dial OSS. A green dot in the profile sidebar marks the active profile. Click its row to edit its mappings.

When an app has several profiles, select one of them and use the **Default profile** picker in the header to choose which profile opens with that app. A star marks that profile in the sidebar. You can also right-click a profile and choose **Set as Default for** its app. To use a different profile temporarily, right-click it and choose **Use for** the active app. To end that temporary selection, choose **Resume Automatic Selection** from the active profile’s context menu.

Open the Dial OSS menu bar menu and point to the connected device. If the current app has multiple profiles, choose one under the app’s name. Changing apps ends that selection. To keep a profile active across apps, choose it under **Manual Profiles**. Choose **Resume Automatic Selection** to follow the frontmost app again.

Assign **Switch Profile → Next Profile for Current App** or **Previous Profile for Current App** to a control to cycle only the profiles bound to the app you’re using. Assign it in **All Applications** so every profile can inherit it. The **Including Manual** choices also cycle through manual profiles. Switching to another app resumes automatic selection for that app. Drag the sidebar divider to fit longer profile names.

Enable **Driver Settings → Profile Switching → Show profile switch overlay** to briefly see the profile name when a mapped control or macro changes between profiles for the current app. The overlay disappears on its own and leaves Notification Center clear.

## Macros

1. Open **Macros…** and click **+** to create a named macro.
2. Choose **Add Step**, select an action or **Wait**, and set the delay before it runs. Repeatable actions also offer a repeat count and interval.
3. Use **Add Group** to define another sequence. Each activation runs one group, then advances to the next group for the following activation.
4. Choose **Done**. In a control’s editor, choose **Run Macro** and select your macro.

![A Premiere Pro macro goes to the previous edit, advances two frames using a repeat count of 2, and adds a marker.](../site/images/dial-oss-macros.png)

A pending macro stops when a new macro starts, the frontmost app changes, or the device disconnects.

## Combinations

Select **All Applications** or a profile, then choose **Combinations…** in the mapping inspector. Select at least two top or side buttons on the diagram, or select one or more buttons and a dial input. Choose an action such as a keyboard shortcut, smooth scrolling, or a macro.

For one-handed use, choose neighboring top buttons or hold a side button with your thumb while using the dial with your fingers. Set these shortcuts in the matching app profile.

- **Premiere Pro.** Press **Top Left + Top Middle** to add a marker (`M`). [Premiere shortcuts](https://helpx.adobe.com/premiere/desktop/get-started/keyboard-shortcuts/default-keyboard-shortcuts.html)
- **After Effects.** Hold **Upper Left** and turn counterclockwise for the previous frame (`Page Up`) or clockwise for the next frame (`Page Down`). With the same button held, use a dial click to start or stop the preview (`Space`). [After Effects shortcuts](https://helpx.adobe.com/after-effects/desktop/get-started/keyboard-shortcuts/keyboard-shortcuts-reference.html)
- **Lightroom Classic.** With a local adjustment brush active, hold **Lower Left** and turn the dial. Turn counterclockwise for a smaller brush (`[`) or clockwise for a larger brush (`]`). [Lightroom Classic shortcuts](https://helpx.adobe.com/lightroom-classic/desktop/introduction-to-lightroom-classic/keyboard-shortcuts.html)

![The After Effects combination editor shows Upper Left plus a clockwise turn assigned to Page Down.](../site/images/dial-oss-combinations.png)

With the D100H connected, choose **Record Combination…**. Hold the buttons together and release one to record a button combination. To include the dial, keep the buttons held while you click, turn, or press and turn it. The dial itself can act as a held input only while turning.

Profiles can inherit, replace, or disable combinations from **All Applications**. The held buttons must match the saved set. When a combination matches, its member presses are used for the combined action. An uncombined press on a participating button waits for release, so a standalone key hold or interval repeat can only send a single press. A dial combination fires on each matching detent. Virtual Shuttle takes priority for its activation control and the turns it uses.

### Available combinations

| Virtual Shuttle trigger | Physical combinations | Virtual zones and transitions | Total |
| --- | ---: | ---: | ---: |
| Off | 755 | 0 | **755** |
| Any side button | 372 | 225 | **597** |
| Press and Turn Dial | 501 | 225 | **726** |
| Click Dial to Toggle | 628 | 225 | **853** |

With Virtual Shuttle off, the physical total includes 120 button-only sets and 635 button-and-dial combinations. A side trigger reserves one button. **Press and Turn Dial** reserves **Press and Turn Counterclockwise** and **Press and Turn Clockwise**. **Click Dial to Toggle** reserves **Dial Click**. Physical counts include combinations available between shuttle sessions and depend on which simultaneous inputs the hardware reports.

## Virtual Shuttle

Open **Driver Settings… → Virtual Shuttle** to choose the default activation. To choose a trigger or **Off** for a profile, use the **Virtual Shuttle** picker below **Control** in the **Diagram** or **List** mapping inspector. Select **Use Driver Default** to resume following the driver setting.

- **Click Dial to Toggle.** Click the dial to enter Virtual Shuttle at Center. Turn to move through the positions, then click again to return to Center and restore normal turns. The mode stays active through pauses and resets when you switch apps or profiles or disconnect the dial. The dial click is reserved for toggling, even when you hold other buttons. The seven buttons keep their mappings. Both kinds of dial turns control the shuttle while it is active.
- **Side button.** Hold the selected side button while turning the dial. Release the button to return to Center.
- **Press and Turn Dial.** Press and turn the dial to move through the positions. The shuttle returns to Center after the configured idle timeout or when you turn the dial normally.

With a Virtual Shuttle trigger enabled for the selected profile, open **Diagram** or **Preview** and use that trigger on your connected D100H. Both views show the current shuttle position and highlight transitions as you turn the dial.

In **Diagram**, click a blue marker along the top of the dial or a position on the shuttle track to edit its mapping. Select **All Applications** to edit mappings shared by profiles.

To map a transition, click a directional arrow between positions on the track. You can also choose a transition from the inspector’s **Control** menu or expand **Shuttle Transitions** in **List**. Set **From** and **To** to any two different positions. Click **Swap** to reverse the direction.

![The Virtual Shuttle track highlights Right 2 to Right 3. The inspector maps that transition to L to speed up playback in Premiere Pro.](../site/images/dial-oss-virtual-shuttle.png)

Zones can run once on entry, repeat, scroll smoothly, or hold modifier keys. A longer transition such as **Center → Right 3** can fire as you turn through the intervening zones. Keep turning in the same direction with no more than half a second between detents. A pause or a reversal starts a new sweep. If several assigned transitions end at the same position, the longest matching transition runs at that detent.

On a return to Center, the driver uses a matching **From → Center** action if you assigned one. Otherwise it runs any assigned adjacent transitions crossed on the way back. The activation control stays reserved.

Drag the body of the optional overlay to move it, or drag any corner to resize it proportionally. Dial OSS remembers the overlay’s size and position. Use **Driver Settings… → Virtual Shuttle → Overlay appearance** to choose **Clear Glass**, **Tinted Glass**, or **Classic**. Clear Glass is the default on macOS 26 or later. Both glass options follow the system’s light or dark appearance. Earlier macOS versions use Classic.

While Virtual Shuttle is active, the Dial OSS menu bar icon shows a ShuttlePRO v2 ring outline and the current level. Left positions show −1 through −7 and right positions show +1 through +7. At Center, **Dial Only** shows two short rotation arrows, one clockwise and one counterclockwise. The **D100H** icon shows 0.

With the dial connected, open **Driver Settings… → Ulanzi D100H → Haptic feedback** and choose **On**, **Off**, or **Virtual Shuttle Only**. This setting applies to all profiles. **Virtual Shuttle Only** turns the tactile detents on when you enter the shuttle, keeps them on at Center, and turns them off when you exit.

With **Press and Turn Dial**, the first step tells the driver you’ve entered the shuttle, so you may feel no detent on that step. If you turn normally before the idle timeout, you may still feel a detent on the first normal step.

Every enabled trigger supports 225 virtual inputs across 15 zones and 210 directed transitions. [Mapping count breakdown](#available-combinations)

### Premiere Pro playback

Use ordinary turns for one-frame steps (`←` and `→`). With **Click Dial to Toggle** active, map **Center → Left 1** to `J` for reverse playback and **Center → Right 1** to `L` for forward playback. Assign the same keys to **Left 2 → Left 3** and **Right 2 → Right 3** to increase playback speed. Map **Left 1 → Center** and **Right 1 → Center** to `K` to stop. Try the mappings with the Program Monitor active. [Adobe’s Premiere playback guide](https://helpx.adobe.com/premiere/desktop/render-and-export/render-sequences-for-playback/play-active-sequence-in-program-monitor.html)

## Settings files

Open **Settings Files** to export all mappings or the selected profile as a `.dialoss` file. A profile export includes referenced macros and profiles. After choosing a file to import, review its contents and choose how to apply it. Full backups can replace your settings, merge everything, or merge selected profiles with the macros and profiles they reference. A merge keeps defaults for apps already in your settings and imports the selected defaults for new apps. During a merge you can include the file’s **All Applications** mappings. Profile files merge into your existing settings.

### Import a Studio preset

1. Export a single-layout D100H preset from Ulanzi Studio as an `.ulanziDeckProfile` or `.zip` file. [Ulanzi Studio preset instructions](https://bbs.ulanzistudio.com/thread-159-1-1.html)
2. In Dial OSS, open **Settings Files → Import Settings → Ulanzi Studio Preset…** and select the file. Click the D100H diagram or a mapping row to inspect that control. **Not imported** explains any skipped actions, including actions that depend on Studio plug-ins.
3. Studio exports omit the application assignment. Use **Choose Application…** to bind the new profile to an installed app, or leave it as a manual profile. Choose **Import Profile** to add it. To activate a manual profile, right-click its row and choose **Use for** the active app, or use a **Switch Profile** mapping that includes manual profiles.

Dial OSS converts shortcuts, text, multimedia, HTTP and HTTPS websites, and actions that open installed macOS apps. It maps supported Studio button and dial gestures to native controls. Multi Action and Multi Action Switch become macros with ordered steps and delays. Review character shortcuts if you use a non-US keyboard layout.

### Import Shuttle settings

1. In Shuttle OSS, choose **Settings Files → Export All Settings → Shuttle OSS Backup…**. You can also export just the current profile. The backup has the `.contourshuttle` extension.
2. In Dial OSS, choose **Settings Files → Import Settings → Shuttle OSS Backup…**. Select the Shuttle model and profiles you want. On longer lists, use **Select All Profiles** or **Clear Profile Selection** below the profile card. ShuttleXpress buttons 1 and 5 can map to either side position and default to the lower buttons. ShuttlePRO v1 and v2 use all four side positions.
3. Click either device diagram or a mapping row to see the source and destination together. The expanded review places the source note on the left and the mapping, action, and repetition on the right. It lists skipped or adjusted actions below the mappings. **Jog Counterclockwise** and **Jog Clockwise** map to **Turn Counterclockwise** and **Turn Clockwise** on the D100H.
4. **Replace All Applications Mappings** is selected when the backup includes defaults for the chosen Shuttle model. Choose **Import Settings** to apply those defaults, the selected profiles, and their referenced macros as one undoable edit. Clear the option and choose **Import Profiles** to keep your current All Applications mappings.

On ShuttlePRO v1 and v2, Buttons **6**, **7**, and **8** map to **Top Left**, **Top Middle**, and **Top Right**. Assigned actions on Buttons 1 and 4 appear under **Skipped** in the review.

![The Premiere Pro import preview shows ShuttlePRO v2 Buttons 6 and 8 mapping to D100H Top Left and Top Right, with notes to the left of the mapping rows.](../site/images/dial-oss-shuttle-import.png)

The import carries over assigned combinations of mapped buttons and combinations of mapped buttons with a jog turn. The review flags combinations with other inputs that the D100H cannot reproduce.

The **Shuttle Ring** picker defaults to **Virtual Shuttle · Click Dial to Toggle**. It preserves separate ring zones and transitions and uses **Dial Click** to toggle Virtual Shuttle in each profile with imported ring mappings. Zones keep their repeat intervals, smooth scrolling, and held shortcuts when supported. Center and transitions keep explicitly configured finite repeats. The review shows any timing adjustments.

You can choose a specific Virtual Shuttle trigger, follow the driver default, or choose **Press and Turn Actions** to convert compatible ring actions to **Press and Turn Counterclockwise** and **Press and Turn Clockwise**.

To migrate an official Contour `.shuttleSettings` or `.contourmmcfgm` file, import it into Shuttle OSS and export a **Shuttle OSS Backup**.

## Draft mappings with Apple Intelligence

1. Select a profile and open **Preview**. Use the sparkle button to show the Agents and Apple Intelligence sidebar. **Settings Files → Agents and Apple Intelligence…** opens the same workspace.
2. Keep the current profile or choose **New Profile**. Use **Start With** to select **Blank Preset** or **Inherit All Applications**. Choose an application or enter a name for a manual profile.
3. Describe a mapping and click **Send**. You can use an example from the empty conversation or click a control in Preview and refer to it as “this control”. For a Premiere Pro profile, try “Set Top Right to M and label it Add marker.” Keep the target app running for live menu lookup. Dial OSS can also check the app’s installed Help.
4. Follow **Drafting steps** to see which sources Dial OSS checks and what it finds. Review proposed mappings on the diagram beside the conversation. Expand **Proposed Changes** for before-and-after details and shortcut sources. Send a follow-up to refine the same draft.
5. Choose **Apply Draft** to save the changes as one undoable edit, or **Discard Draft** to return the diagram to the saved mappings. Use **Start Over** to clear the conversation and pick a new destination.

![The Add marker draft highlights Top Right on the Premiere Pro diagram beside the Apple Intelligence conversation.](../site/images/dial-oss-apple-intelligence.png)

On an application profile, ask “What shortcuts does this app have?” to see verified commands, keys, and sources in the conversation. You can refer to an option by number in a follow-up, such as “Option 2 on Top Left.” Dial OSS checks that the listed shortcut still matches before staging it. To update a selected control while keeping its description, ask “F7 on that selected button instead. Keep the label.”

For a keyboard shortcut you already know, give the control and keys directly, such as “Map Top Left to Command+K.” You can copy, move, or swap existing button and dial mappings, including their notes and compatible repeat settings. For example, “Swap Top Left and Top Right” uses the actions already in the draft. If a request leaves the control or action unclear, the assistant asks for the missing detail before proposing a change.

Drafting runs on this Mac with Apple’s on-device model. It requires an Apple Intelligence-capable Apple silicon Mac on macOS 26 or later, with Apple Intelligence enabled and its model ready. The mapping editor, Preview, MCP tools, and explicit JSON edits are available on Intel and macOS 15. [Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel)

## Connect a local MCP client

Choose **Help → Copy MCP Configuration** for the path to the `dial-oss-mcp` executable. Configure your client to launch it over stdio. For an app installed in Applications, a client with an `mcpServers` configuration uses this entry.

```json
{
  "mcpServers": {
    "dial-oss": {
      "command": "/Applications/Dial OSS.app/Contents/MacOS/dial-oss-mcp"
    }
  }
}
```

Choose **Help → Show Preset Skill in Finder** for the preset-authoring skill. Use your connected client to inspect profiles, look up shortcuts, and review a backup before applying it through **Settings Files**. [MCP tool reference](MCPTools.md)

## Apply approved preset edits

In an ACP client such as IntelliJ or Zed, add `/Applications/Dial OSS.app/Contents/MacOS/dial-oss-agent` as the command and `acp` as its argument. Choose **Help → Agent Edit Setup** in Dial OSS for these instructions. ACP prompts use the same on-device Apple Intelligence model. Review the before-and-after rows in the client and approve or reject the proposed changes.

For explicit JSON proposals from a terminal, use the same executable without `acp`. To see the full format, call MCP’s `describe_preset_schema`. This example binds a physical button in All Applications to Play/Pause.

```json
{
  "version": 1,
  "operations": [
    {"kind": "binding", "trigger": "topLeft", "action": "media", "value": "playPause"}
  ]
}
```

```sh
agent="/Applications/Dial OSS.app/Contents/MacOS/dial-oss-agent"
"$agent" prepare proposal.json
"$agent" apply REVIEW_ID
```

Read the review from `prepare` before replacing `REVIEW_ID` with its returned ID. Run `"$agent" discard REVIEW_ID` to reject it. A proposal can create, rename, or copy a profile, or bind physical controls, gestures, combinations, and Virtual Shuttle inputs. If mappings change before apply, prepare and review the proposal again. An approved batch is one **Undo** entry. After restarting Settings, the latest approved edit can still be undone when the current mappings match that edit.

## Undo and redo

Use **Edit → Undo** (Command–Z) or **Redo** (Shift–Command–Z) in Settings. The menu names the change, including mapping edits, macro changes, profile changes, settings imports, sidebar resizing, and driver preferences. Typing a description or text action remains one edit until you leave the field. Saving the Macros editor and applying a settings import each make one edit.

## Set standby and sleep timers

With the dial connected, open **Driver Settings… → Ulanzi D100H**. Both timers apply to the dial across all profiles.

- **Standby timer** sets how long the dial can sit idle before entering standby. If the dial misses the first few steps when you turn it after a pause, try a longer interval or **Off**.
- **Sleep timer** sets when the idle dial enters a deeper power-saving state.

Choosing **Off** disables only that timer. Dial OSS reads both timers when the dial connects and reads back each change to verify it.

## Keep the driver running

Closing Settings quits the editor. **Dial OSS Driver** keeps the dial connected, runs your mappings, and listens for the global Settings shortcut in the background. In **Driver Settings…**, set **Show menu bar icon** to **When Connected** (default), **Always**, or **Never**. The menu shows the connection status, active profile, and battery percentage when the D100H reports it. It also has shortcuts to **Settings…** and **Bluetooth Settings…**.

Open **Dial OSS** from the Dock or Applications to reach Settings while disconnected. While the driver is running, you can also use the global Settings shortcut, **Control–Option–Command–D** by default. Choose **Help → Dial OSS Help** for the offline guide. In **Driver Settings…**, change the shortcut or enable **Launch at login** to start the driver when you sign in. If macOS asks for login-item approval, use **Open Login Items Settings…**.

In **Driver Settings… → Appearance**, choose **D100H** or **Dial Only** independently for the Dock and menu bar. Both default to **Dial Only**, which is also the Finder icon.

To stop the driver, choose **Quit Driver** from the menu bar. If the icon is hidden, set **Show menu bar icon** to **Always** in **Driver Settings…** first. The dial can resume its factory controls when the driver stops sending its heartbeat. To start the driver again, reopen **Dial OSS** or choose **Reconnect** in **Driver Settings…** if Settings is still open.

If Dial OSS keeps searching, quit Ulanzi Studio and wake the dial. For USB, check that you have the Dual-Mode model and try a cable that can transfer files. For Bluetooth, select the pairing slot for this Mac and check that **Dial OSS Driver** is enabled in **System Settings → Privacy & Security → Bluetooth**. Choose **Reconnect** in **Driver Settings…** to retry. Battery and device information appear as the dial supplies them.
