const {GLib, Meta} = imports.gi;
const {SignalManager} = imports.misc.signalManager;
const {TileMode, MotionDirection, MaximizeFlags, SizeChange} = Meta;

const stateDir = GLib.build_filenamev([GLib.get_user_state_dir(), 'cinnamon-window-positions']);
const stateFile = GLib.build_filenamev([stateDir, 'positions.json']);
const signals = new SignalManager();
let positions;
let restoring = false;

// Use Muffin's own tiles so dragging out of a tile and Super+Arrow still work.
const pushes = {
    [TileMode.LEFT]: [MotionDirection.LEFT],
    [TileMode.RIGHT]: [MotionDirection.RIGHT],
    [TileMode.TOP]: [MotionDirection.UP],
    [TileMode.BOTTOM]: [MotionDirection.DOWN],
    [TileMode.ULC]: [MotionDirection.LEFT, MotionDirection.UP],
    [TileMode.URC]: [MotionDirection.RIGHT, MotionDirection.UP],
    [TileMode.LLC]: [MotionDirection.LEFT, MotionDirection.DOWN],
    [TileMode.LRC]: [MotionDirection.RIGHT, MotionDirection.DOWN],
};

function appKey(win) {
    // Leave dialogs, fixed-size windows and picture-in-picture alone.
    if (!win || win.get_window_type() !== Meta.WindowType.NORMAL || win.get_transient_for() ||
        !win.resizeable || !win.allows_move() || win.is_fullscreen() || win.is_skip_taskbar() ||
        (win.is_above() && win.is_on_all_workspaces()))
        return null;

    // Stickies manages each note's bounds itself. Its skip-taskbar hint can
    // arrive after map, but the note already has its own class and role.
    const wmClass = win.get_wm_class();
    if (!wmClass || wmClass === 'notes-sticky' || win.get_role() === 'notes-sticky')
        return null;

    // Chrome web apps share the browser's class but have distinct instances.
    return JSON.stringify([wmClass, win.get_wm_class_instance()]);
}

function positionOf(win) {
    // Store fractions of the usable area so a different RDP resolution or
    // panel size does not put a window off screen.
    const area = win.get_work_area_current_monitor();
    const rect = win.get_frame_rect();
    const position = {
        monitor: win.get_monitor(),
        x: (rect.x - area.x) / area.width,
        y: (rect.y - area.y) / area.height,
        width: rect.width / area.width,
        height: rect.height / area.height,
    };

    // A tile with a manually adjusted divider needs its exact geometry.
    const standard = (size, full) => size === full || Math.abs(2 * size - full) <= 1;
    if (win.get_maximized() === MaximizeFlags.BOTH)
        position.tile = TileMode.MAXIMIZED;
    else if (win.tile_mode && standard(rect.width, area.width) && standard(rect.height, area.height))
        position.tile = win.tile_mode;

    return position;
}

function remember(...windows) {
    let changed = false;
    for (const win of windows) {
        const key = appKey(win);
        if (key && win.get_compositor_private()) {
            positions[key] = positionOf(win);
            changed = true;
        }
    }
    if (!changed)
        return;

    GLib.mkdir_with_parents(stateDir, 0o700);
    GLib.file_set_contents(stateFile, JSON.stringify(positions));
}

function place(win) {
    const key = appKey(win);
    if (!key)
        return;

    const pos = positions[key] ?? {tile: TileMode.LEFT, x: 0, y: 0, width: 0.5, height: 1};
    if (pos.monitor >= 0 && pos.monitor < global.display.get_n_monitors())
        win.move_to_monitor(pos.monitor);

    if (pos.tile === TileMode.MAXIMIZED) {
        win.maximize(MaximizeFlags.BOTH);
        return;
    }

    if (win.get_maximized())
        win.unmaximize(MaximizeFlags.BOTH);
    for (const direction of pushes[pos.tile] ?? [])
        global.display.push_tile(win, direction);
    if (win.tile_mode === pos.tile)
        return;

    // Floating windows and apps whose minimum size prevents native tiling.
    const area = win.get_work_area_current_monitor();
    const width = Math.min(area.width, Math.round(area.width * pos.width));
    const height = Math.min(area.height, Math.round(area.height * pos.height));
    win.move_resize_frame(false,
        area.x + Math.max(0, Math.min(Math.round(area.width * pos.x), area.width - width)),
        area.y + Math.max(0, Math.min(Math.round(area.height * pos.y), area.height - height)),
        width, height);
}

function init() {}

function enable() {
    positions = {};
    if (GLib.file_test(stateFile, GLib.FileTest.EXISTS)) {
        try {
            const [, bytes] = GLib.file_get_contents(stateFile);
            positions = JSON.parse(new TextDecoder().decode(bytes));
        } catch (error) {
            global.logError(error);
        }
    }

    signals.connect(global.window_manager, 'map', (_, actor) => {
        restoring = true;
        try {
            place(actor.meta_window);
        } finally {
            restoring = false;
        }
    });

    // Grabbing a shared divider can resize both windows. A simple click on
    // the title bar is also a grab, but should not change the app's default.
    const beforeDrag = new Map();
    signals.connect(global.display, 'grab-op-begin', (_, display, win) => {
        if (!win)
            return;
        for (const w of [win.get_tile_match(false), win.get_tile_match(true), win]) {
            if (w)
                beforeDrag.set(w, w.get_frame_rect());
        }
    });
    signals.connect(global.display, 'grab-op-end', () => {
        const moved = [];
        for (const [win, rect] of beforeDrag) {
            if (!rect.equal(win.get_frame_rect()))
                moved.push(win);
        }
        beforeDrag.clear();
        remember(...moved);
    });

    // Keyboard tiling and maximizing emit size-change just before Muffin
    // applies the new frame. Ignore changes caused by our own placement.
    signals.connect(global.window_manager, 'size-change', (_, actor, change) => {
        const win = actor.meta_window;
        if (restoring || !win.has_focus() || global.display.get_grab_op() !== Meta.GrabOp.NONE ||
            ![SizeChange.TILE, SizeChange.MAXIMIZE, SizeChange.UNMAXIMIZE].includes(change))
            return;

        GLib.idle_add(GLib.PRIORITY_DEFAULT_IDLE, () => {
            if (positions)
                remember(win);
            return GLib.SOURCE_REMOVE;
        });
    });
}

function disable() {
    signals.disconnectAllSignals();
    positions = null;
}
