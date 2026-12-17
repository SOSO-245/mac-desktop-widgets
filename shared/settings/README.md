# Independent applications, shared settings UI

Each of the six applications owns one settings window. Apps, bundle identifiers,
processes, data directories, Keychain records and update feeds remain independent.

The canonical files in this directory provide the window/sidebar, menu-bar style
editor, desktop/popover appearance, and Sparkle settings. Each app supplies pages
and callbacks that reuse its existing controllers; opening a settings page must
not create a second data store, request a permission, change a connection, or reset
existing preferences. Navigation has its own `settings.selectedPage.v1` key in
each application's existing defaults domain.

The settings synchronization script distributes AppSettings, MenuCustomization
and StatusPopover to projects with the same interface. Use
`python3 scripts/sync_shared_settings.py --check` to detect drift.
The shared Sparkle interface lives in `shared/ToolboxKit/Adapters/AppUpdater.swift`.
The build scripts compile that adapter directly.

Display controls save immediately. Connection credentials and server changes keep
their original explicit validation and save action. Visited settings pages retain
unsaved fields while navigating within the same window. Quick actions such as
refresh, source switching, node selection and opening a calendar remain outside
the settings hierarchy.

The menu and desktop card expose `设置…`; old settings callbacks route into the
same window rather than creating separate appearance or menu-editor windows.
