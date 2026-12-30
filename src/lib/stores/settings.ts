import { invoke } from '@tauri-apps/api/core';

export interface SystemPrompt {
  id: string;
  name: string;
  content: string;
}

/** Mirrors `Settings` in src-tauri/src/settings.rs, which owns every default. */
export interface AppSettings {
  url: string;
  ocr_model: string;
  extraction_url: string;
  extraction_model: string;
  receipt_dirs: string[];
  json_schema_keys: string[];
  system_prompts: SystemPrompt[];
  active_system_prompt_id: string;
}

export const loadSettings = () => invoke<AppSettings>('get_settings');

export const saveSettings = (settings: AppSettings) => invoke<void>('save_settings', { settings });
