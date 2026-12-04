import { normalizeDicebearUrl } from '@shared/api/apiClient';
import { generateRandomAvatarSet } from '@shared/utils/dicebear';

let presets = null;

/** The characters the photo step offers: one set per visit. */
export function photoPresets() {
  presets ??= generateRandomAvatarSet(5);
  return presets;
}

/** Loads their pictures while the step before is on screen. */
export function preloadPhotoPresets() {
  for (const { url } of photoPresets()) new Image().src = normalizeDicebearUrl(url);
}
