// The household's Kids setup: which profile is the Kids profile, the parents'
// rules, whose turn it is. It belongs to the household, not to one device, so
// every device and login sees the same Kids profile.

const MAX_PART_BYTES = 64000;

function plainObject(value) {
  return value && typeof value === 'object' && !Array.isArray(value);
}

function profileNumber(value) {
  if (value == null) return null;
  const n = Number(value);
  return Number.isInteger(n) && n >= 1 && n <= 1000000 ? n : null;
}

function part(value, name) {
  if (value == null) return null;
  if (!plainObject(value)) throw new Error(`Kids ${name} must be an object.`);
  if (Buffer.byteLength(JSON.stringify(value)) > MAX_PART_BYTES) {
    throw new Error(`Kids ${name} is too large.`);
  }
  return value;
}

export function parseKidsState(raw, now = new Date()) {
  if (!plainObject(raw)) throw new Error('Kids settings must be an object.');
  const stamp = Date.parse(raw.updatedAtUtc);
  return {
    profileId: profileNumber(raw.profileId),
    sourceProfileId: profileNumber(raw.sourceProfileId),
    config: part(raw.config, 'settings'),
    turn: part(raw.turn, 'turn'),
    updatedAtUtc: new Date(Number.isFinite(stamp) ? stamp : now.getTime()).toISOString(),
  };
}

/// The newer of two saved versions (the stored one wins a tie).
export function newerKids(stored, incoming) {
  if (!stored) return incoming;
  const a = Date.parse(stored.updatedAtUtc);
  const b = Date.parse(incoming.updatedAtUtc);
  return Number.isFinite(a) && b > a ? incoming : stored;
}
