// The floating widget window: anchored to a corner of the primary monitor's work area
// (12px from the edges and the taskbar / Dock), optionally always-on-top ("pinned").
// By default it hides as soon as it loses focus, like a tray flyout; as a desktop
// widget ("keep open") it stays where it is.

use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use tauri::{AppHandle, Manager, PhysicalPosition, PhysicalSize, Runtime, State, WebviewWindow, Window};

use crate::tray;

const MAIN_WINDOW: &str = "main";
/// Gap between the widget and the screen edges / taskbar, in logical pixels.
const MARGIN: f64 = 12.0;
/// A tray click right after a blur-hide is treated as "hide", not "show again".
const BLUR_TOGGLE_GRACE: Duration = Duration::from_millis(400);

/// Screen corners, as sent by the UI ("bottom-right", ...).
const CORNER_BOTTOM_RIGHT: u8 = 0;
const CORNER_BOTTOM_LEFT: u8 = 1;
const CORNER_TOP_RIGHT: u8 = 2;
const CORNER_TOP_LEFT: u8 = 3;

fn parse_corner(corner: &str) -> u8 {
    match corner {
        "bottom-left" => CORNER_BOTTOM_LEFT,
        "top-right" => CORNER_TOP_RIGHT,
        "top-left" => CORNER_TOP_LEFT,
        _ => CORNER_BOTTOM_RIGHT,
    }
}

pub struct WidgetState {
    pinned: AtomicBool,
    keep_open: AtomicBool,
    corner: AtomicU8,
    blur_hide_suppressed: AtomicBool,
    launched_minimized: bool,
    shown_once: AtomicBool,
    last_blur_hide: Mutex<Option<Instant>>,
    /// Last size set by the UI. Hidden windows may report 0x0 on some platforms.
    last_size: Mutex<Option<PhysicalSize<u32>>>,
}

impl WidgetState {
    pub fn new(launched_minimized: bool) -> Self {
        Self {
            pinned: AtomicBool::new(false),
            keep_open: AtomicBool::new(false),
            corner: AtomicU8::new(CORNER_BOTTOM_RIGHT),
            blur_hide_suppressed: AtomicBool::new(false),
            launched_minimized,
            shown_once: AtomicBool::new(false),
            last_blur_hide: Mutex::new(None),
            last_size: Mutex::new(None),
        }
    }
}

fn main_window<R: Runtime>(app: &AppHandle<R>) -> Option<WebviewWindow<R>> {
    app.get_webview_window(MAIN_WINDOW)
}

/// Work area (screen minus taskbar/Dock) and scale factor of the primary monitor.
fn primary_work_area<R: Runtime>(window: &WebviewWindow<R>) -> Option<(PhysicalPosition<i32>, PhysicalSize<u32>, f64)> {
    let monitor = window
        .primary_monitor()
        .ok()
        .flatten()
        .or_else(|| window.current_monitor().ok().flatten())?;
    let area = monitor.work_area();
    Some((area.position, area.size, monitor.scale_factor()))
}

/// Places a window of `size` (physical pixels) in the chosen corner of the work area.
fn anchor<R: Runtime>(window: &WebviewWindow<R>, size: PhysicalSize<u32>) -> tauri::Result<()> {
    let Some((pos, area, scale)) = primary_work_area(window) else {
        return Ok(());
    };
    let corner = window.state::<WidgetState>().corner.load(Ordering::Relaxed);
    let margin = (MARGIN * scale).round() as i32;
    let left = pos.x + margin;
    let top = pos.y + margin;
    let right = pos.x + area.width as i32 - size.width as i32 - margin;
    let bottom = pos.y + area.height as i32 - size.height as i32 - margin;
    let (x, y) = match corner {
        CORNER_BOTTOM_LEFT => (left, bottom),
        CORNER_TOP_RIGHT => (right, top),
        CORNER_TOP_LEFT => (left, top),
        _ => (right, bottom),
    };
    window.set_position(PhysicalPosition::new(x.max(pos.x), y.max(pos.y)))
}

fn anchor_current<R: Runtime>(window: &WebviewWindow<R>) -> tauri::Result<()> {
    let remembered = window.state::<WidgetState>().last_size.lock().ok().and_then(|s| *s);
    let size = match remembered {
        Some(size) => size,
        None => {
            let outer = window.outer_size()?;
            if outer.width > 0 && outer.height > 0 {
                outer
            } else {
                window.inner_size()?
            }
        }
    };
    anchor(window, size)
}

pub fn show<R: Runtime>(app: &AppHandle<R>) {
    if let Some(window) = main_window(app) {
        let _ = anchor_current(&window);
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
        tray::set_widget_visible(app, true);
    }
}

/// Every hide goes through here so the tray icon gets its tooltip back.
fn hide_window<R: Runtime>(window: &Window<R>) {
    let _ = window.hide();
    tray::set_widget_visible(window.app_handle(), false);
}

pub fn hide<R: Runtime>(app: &AppHandle<R>) {
    if let Some(window) = main_window(app) {
        let _ = window.hide();
        tray::set_widget_visible(app, false);
    }
}

/// Tray left-click: show if hidden, hide if visible.
pub fn toggle<R: Runtime>(app: &AppHandle<R>) {
    let Some(window) = main_window(app) else { return };
    let state = app.state::<WidgetState>();
    // Clicking the tray icon first takes focus away from the widget. A flyout hides on
    // that, so don't immediately bring it back; a desktop widget that just lost focus
    // was in front, so the click means "hide".
    let just_blurred = state
        .last_blur_hide
        .lock()
        .ok()
        .and_then(|t| *t)
        .is_some_and(|t| t.elapsed() < BLUR_TOGGLE_GRACE);
    if window.is_visible().unwrap_or(false) {
        // A desktop widget that other windows cover is brought to the front instead.
        let covered = state.keep_open.load(Ordering::Relaxed) && !state.pinned.load(Ordering::Relaxed) && !just_blurred;
        if covered {
            show(app);
        } else {
            let _ = window.hide();
            tray::set_widget_visible(app, false);
        }
        return;
    }
    if !just_blurred {
        show(app);
    }
}

/// Tray menu "Show / Hide Widget" (no blur race involved).
pub fn toggle_from_menu<R: Runtime>(app: &AppHandle<R>) {
    let Some(window) = main_window(app) else { return };
    if window.is_visible().unwrap_or(false) {
        let _ = window.hide();
        tray::set_widget_visible(app, false);
    } else {
        show(app);
    }
}

/// Unpinned widgets behave like a tray flyout and hide when you click elsewhere.
pub fn on_blur<R: Runtime>(window: &Window<R>) {
    if window.label() != MAIN_WINDOW {
        return;
    }
    let state = window.state::<WidgetState>();
    if state.keep_open.load(Ordering::Relaxed) {
        // Remembered so a tray click right after this hides the widget (see `toggle`).
        if let Ok(mut last) = state.last_blur_hide.lock() {
            *last = Some(Instant::now());
        }
        return;
    }
    if state.pinned.load(Ordering::Relaxed) || state.blur_hide_suppressed.load(Ordering::Relaxed) {
        return;
    }
    if window.is_visible().unwrap_or(false) {
        hide_window(window);
        if let Ok(mut last) = state.last_blur_hide.lock() {
            *last = Some(Instant::now());
        }
    }
}

/// Resizes the widget (logical px), applies always-on-top and re-anchors it.
#[tauri::command]
pub fn apply_window_layout(
    window: WebviewWindow,
    state: State<'_, WidgetState>,
    width: f64,
    height: f64,
    pinned: bool,
    keep_open: bool,
    corner: String,
) -> Result<(), String> {
    state.pinned.store(pinned, Ordering::Relaxed);
    state.keep_open.store(keep_open, Ordering::Relaxed);
    state.corner.store(parse_corner(&corner), Ordering::Relaxed);
    window.set_always_on_top(pinned).map_err(|e| e.to_string())?;

    let (scale, max_height) = match primary_work_area(&window) {
        Some((_, area, scale)) => (scale, (area.height as f64 / scale - 2.0 * MARGIN).max(200.0)),
        None => (window.scale_factor().unwrap_or(1.0), 900.0),
    };
    let w = width.clamp(200.0, 800.0);
    let h = height.clamp(120.0, max_height);
    let size = PhysicalSize::new((w * scale).round() as u32, (h * scale).round() as u32);
    // GTK ignores resize requests for non-resizable windows once they are shown, so on
    // Linux the size is pinned with min/max constraints instead.
    #[cfg(target_os = "linux")]
    {
        let logical = tauri::LogicalSize::new(w, h);
        let _ = window.set_resizable(true);
        let _ = window.set_min_size(Some(logical));
        let _ = window.set_max_size(Some(logical));
    }
    window.set_size(size).map_err(|e| e.to_string())?;
    if let Ok(mut last) = state.last_size.lock() {
        *last = Some(size);
    }
    anchor(&window, size).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn hide_widget(app: AppHandle) {
    hide(&app);
}

/// Called by the UI after its first render. Shows the widget unless the app was
/// started by the OS autostart entry (then it stays in the tray), but a desktop
/// widget is always shown.
#[tauri::command]
pub fn widget_ready(app: AppHandle, state: State<'_, WidgetState>, desktop_widget: bool) {
    if state.shown_once.swap(true, Ordering::Relaxed) {
        return;
    }
    if desktop_widget {
        state.keep_open.store(true, Ordering::Relaxed);
    }
    if desktop_widget || !state.launched_minimized {
        show(&app);
    }
}

/// Native file dialogs take focus; don't let that hide the widget while one is open.
pub fn with_blur_hide_suppressed<R: Runtime, T>(app: &AppHandle<R>, f: impl FnOnce() -> T) -> T {
    let state = app.state::<WidgetState>();
    state.blur_hide_suppressed.store(true, Ordering::Relaxed);
    let result = f();
    state.blur_hide_suppressed.store(false, Ordering::Relaxed);
    result
}
