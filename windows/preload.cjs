'use strict';
const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('tz', {
  get: () => ipcRenderer.invoke('state'),
  action: (name, payload) => ipcRenderer.invoke('action', name, payload),
  onState(handler) {
    const listener = (_, state) => handler(state);
    ipcRenderer.on('snapshot', listener);
    return () => ipcRenderer.off('snapshot', listener);
  }
});
