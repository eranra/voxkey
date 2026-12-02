const { PATHS, APP_VERSION } = require('./config');
const { KEYSTATE_HELPERS, SHORTCUTS, shortcutChoices } = require('./shortcutManager');

/**
 * Builds the tray menu as plain data, so it can be tested without Electron.
 * Each item is { label, command } | { label, enabled: false } | { label, checked, command } |
 * { label, type: 'radio'|'checkbox', checked, command } | { label, submenu } | { type: 'separator' }.
 */
function buildTrayMenuModel({
  version = APP_VERSION,
  updateLabel = null,
  checkForUpdates = true,
  voiceMode = 'toggle',
  voiceShortcut = 'f8',
  startWithSystem = false,
  showDockIcon = false,
  platform = process.platform
} = {}) {
  const separator = { type: 'separator' };
  const top = updateLabel ? [{ label: updateLabel, command: 'update' }, separator] : [];
  // 'hold' needs key-release detection, which the platform key-state helper provides.
  const holdSupported = Boolean(KEYSTATE_HELPERS[platform]);
  const shortcutLabel = (SHORTCUTS[voiceShortcut] || SHORTCUTS.f8).label;
  return [
    ...top,
    { label: `VoxKey v${version}`, enabled: false },
    separator,
    { label: 'Show / Hide Keyboard', command: 'toggleKeyboard' },
    {
      label: 'Voice Typing Mode',
      submenu: [
        {
          label: 'Toggle — stays on until pressed again',
          type: 'radio',
          checked: voiceMode === 'toggle',
          command: 'setVoiceModeToggle'
        },
        {
          label: 'Stops after silence',
          type: 'radio',
          checked: voiceMode === 'until-silence',
          command: 'setVoiceModeUntilSilence'
        },
        ...(holdSupported
          ? [
              {
                label: 'Hold shortcut — listens while held',
                type: 'radio',
                checked: voiceMode === 'hold',
                command: 'setVoiceModeHold'
              }
            ]
          : [])
      ]
    },
    {
      label: 'Voice Shortcut',
      submenu: shortcutChoices(platform).map((choice) => ({
        label: choice.label,
        type: 'radio',
        checked: voiceShortcut === choice.key,
        command: `setVoiceShortcut:${choice.key}`
      }))
    },
    separator,
    { label: 'About VoxKey', command: 'about' },
    { label: 'Check for Updates…', command: 'checkUpdates' },
    { label: 'Check for Updates Automatically', type: 'checkbox', checked: checkForUpdates, command: 'toggleAutoUpdate' },
    { label: 'Start VoxKey When I Sign In', type: 'checkbox', checked: startWithSystem, command: 'toggleStartWithSystem' },
    // The dock icon is off by default: VoxKey lives in the menu bar and the keyboard.
    ...(platform === 'darwin'
      ? [{ label: 'Show Dock Icon', type: 'checkbox', checked: showDockIcon, command: 'toggleShowDockIcon' }]
      : []),
    separator,
    { label: 'Quit VoxKey', command: 'quit' }
  ];
}

/** Turns the menu model into an Electron menu template. `run(command)` handles clicks. */
function toMenuTemplate(model, run) {
  return model.map((item) => {
    if (item.type === 'separator') return { type: 'separator' };
    const entry = { label: item.label };
    if (item.enabled === false) entry.enabled = false;
    if (item.type === 'checkbox' || item.type === 'radio') {
      entry.type = item.type;
      entry.checked = item.checked;
    }
    if (item.submenu) entry.submenu = toMenuTemplate(item.submenu, run);
    if (item.command) entry.click = () => run(item.command);
    return entry;
  });
}

/**
 * Tray icon file for each system (made by scripts/make-icons.js):
 * - macOS: a black "template" image; macOS colors it to match a light or dark menu bar.
 * - Windows: the colored waveform.
 */
function trayIconFile(platform) {
  return platform === 'darwin' ? PATHS.trayIconMac : PATHS.trayIconWin;
}

class TrayManager {
  constructor(electron = require('electron')) {
    this.electron = electron;
    this.tray = null;
    this.run = () => {};
  }

  /** `run(command)` is called with the menu command names from `buildTrayMenuModel`. */
  createTray(run, options = {}) {
    const { Tray, nativeImage } = this.electron;
    this.run = run;

    const icon = nativeImage.createFromPath(trayIconFile(process.platform));
    if (process.platform === 'darwin') icon.setTemplateImage(true);

    this.tray = new Tray(icon);
    const shortcut = (SHORTCUTS[options.voiceShortcut] || SHORTCUTS.f8).label;
    this.tray.setToolTip(`VoxKey v${APP_VERSION}\nPress ${shortcut} to dictate\nClick to Show/Hide`);
    this.refresh(options);

    this.tray.on('click', () => run('toggleKeyboard'));
    return this.tray;
  }

  /** Rebuilds the menu, for example when an update is found or a setting changes. */
  refresh(options = {}) {
    if (!this.tray) return;
    const { Menu } = this.electron;
    const shortcut = (SHORTCUTS[options.voiceShortcut] || SHORTCUTS.f8).label;
    this.tray.setToolTip(`VoxKey v${APP_VERSION}\nPress ${shortcut} to dictate\nClick to Show/Hide`);
    const template = toMenuTemplate(buildTrayMenuModel(options), this.run);
    this.tray.setContextMenu(Menu.buildFromTemplate(template));
  }

  destroy() {
    if (this.tray) {
      try {
        this.tray.destroy();
      } catch (e) {}
      this.tray = null;
    }
  }
}

module.exports = {
  buildTrayMenuModel,
  toMenuTemplate,
  trayIconFile,
  TrayManager
};
