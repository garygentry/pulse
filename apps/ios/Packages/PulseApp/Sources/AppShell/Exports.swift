/// Status presentation (tones, the web-pinned status tables, `StatusLabel`) lives in StatusUI so the widget
/// extension can use it without AppShell. AppShell re-exports it, so every `import AppShell` still sees those types.
@_exported import StatusUI
