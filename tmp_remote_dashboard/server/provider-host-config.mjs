export function normalizeProviderHost(value) {
  const invalid = () => {
    throw new Error(
      'Provider host must be an HTTP(S) base URL or legacy host, ' +
      'without credentials, query parameters, or a fragment.'
    );
  };

  if (typeof value !== 'string') invalid();
  const text = value.trim();

  if (!text || text.length > 2048 || /[\s\\{}]/.test(text)) invalid();

  const explicit = text.includes('://');
  let url;
  try {
    url = new URL(explicit ? text : `https://${text}`);
  } catch {
    invalid();
  }

  if (
    !['http:', 'https:'].includes(url.protocol) ||
    !url.hostname ||
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    text.includes('?') ||
    text.includes('#')
  ) {
    invalid();
  }

  const normalized = url.toString().replace(/\/+$/, '');
  return explicit ? normalized : normalized.slice('https://'.length);
}