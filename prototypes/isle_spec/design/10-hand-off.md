# 10 · Stash & hand off

The notch is the one place that stays put while you switch apps. So it works as a pocket: drop files on it, go somewhere else, and pull them back down where you need them.

## The flow

| Step | What you do | What Isle does |
| --- | --- | --- |
| 1 · Select | Shift-click, Command-click, or drag a box on the desktop | Selected files get a 16% white plate and a blue name pill, like Finder |
| 2 · Carry | Drag any selected file | The whole selection lifts as a **fanned stack** with a red count badge. Back cards trail the pointer. |
| 3 · Stash | Drop on Orbit's centre | The stack is sucked into the dial (staggered 40 ms per card), and the compact Shelf shows `3 items` |
| 4 · Switch app | Click WhatsApp in the Dock or taskbar | The window opens out of the Dock. The Shelf waits, unchanged. |
| 5 · Pull down | Press on the compact Shelf and pull | Past 5 pt, the stack pours out of the notch into your hand. The Shelf hides while you hold its files. |
| 6 · Drop | Over a chat | The chat shows a dashed green target and `Send 3 items to Maya Chen`. Let go and the message appears. |

Dropping elsewhere:

* **On the desktop:** files are set down in a neat row at the drop point (88 pt apart), and leave the Shelf.
* **Back on the notch** (within 80 pt of the top and 170 pt of centre), or anywhere else on the window: the stack flies back in and nothing changes.

Single files come out of the expanded Shelf: drag a tile. `Drag all` in the Shelf header takes the whole stack.

## The stack

```
     ┌───┐3   ← count badge: #FF3B30, 21 pt, white 11.5 Bold, on the lead card
    ┌┴──┐│
   ┌┴──┐││    ← up to four cards, rotated −3°, 7°, −10°, 12°
   │   │┘┘
   └───┘
```

* **Lead card:** follows the pointer exactly.
* **Card i:** follows with a `0.09 × i` s ease-out (`0.2, 0.8, 0.3, 1`), so the stack stretches like something physical, then gathers when you stop.
* **Shadow:** `0 12 18 rgba(0,0,0,.45)`.
* **Scale:** 1.08 far from the notch, shrinking toward 0.68 as Orbit opens, and 0.9 over a drop target.
* **Badge:** hidden once Orbit is open, because Orbit's centre shows its own count.

## Orbit with several files

* **Centre:** a fan of up to three icons, a count badge, and `3 files`.
* **Same kind:** that kind's tool set. Merge PDFs only appears for more than one PDF, and Make PDF becomes Combine to PDF for several images.
* **Mixed kinds:** the tools that work for everything: Make archive · Make PDF · AirDrop · WhatsApp · Share.

## WhatsApp

WhatsApp is an Orbit tool for every file kind (`#25D366`, the WhatsApp glyph). Dropping on it sends to the most recent chat; the send card names the person. A long hover (600 ms) on the tool should fan out the three most recent contacts as a small arc outside the rim. That is designed but not yet in the prototype.

## Native notes

* **macOS:** the Shelf is an `NSDraggingSource`. Start the session with one `NSDraggingItem` per file, using `draggingFormation = .stack` while inside Isle's window and `.default` once the pointer leaves, so the target app receives real file URLs. Files dropped on the notch should be copied into a sandboxed Shelf folder, so they survive the original being moved.
* **Windows:** `DragDrop.StartDragAsync` with a `DataPackage` containing `StorageItems`. Draw the stack yourself with a `DragUI` custom visual.
* **The app switch is the OS's own** (Command-Tab, Dock, taskbar). Isle never switches apps; it just stays put.
