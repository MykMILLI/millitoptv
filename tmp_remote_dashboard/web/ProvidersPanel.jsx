import React, { useEffect, useState } from 'react';

function defaultProvider() {
  return {
    id: `provider-${Date.now()}`,
    name: '',
    type: 'templated_m3u',
    enabled: true,
    order: 10,
    hostsText: '',
    hostMigrationsText: '',
    extraDefaults: {},
    liveTemplate: '',
    moviesTemplate: '',
    seriesTemplate: '',
    hostTemplate: 'https://{host}',
    seriesStartPage: '1',
    seriesEndPage: '10',
    epgTemplate: '',
  };
}

function toEditor(provider) {
  const templates = provider.templates ?? {};
  const defaults = provider.defaults ?? {};
  return {
    id: provider.id ?? '',
    name: provider.name ?? '',
    type: provider.type ?? 'templated_m3u',
    enabled: provider.enabled !== false,
    order: String(provider.order ?? 10),
    hostsText: Array.isArray(provider.hosts) ? provider.hosts.join('\n') : '',
    hostMigrationsText: Object.entries(defaults.hostMigrations ?? {})
      .map(([before, after]) => `${before} -> ${after}`).join('\n'),
    extraDefaults: defaults,
    liveTemplate: templates.live ?? '',
    moviesTemplate: templates.movies ?? '',
    seriesTemplate: templates.series ?? '',
    hostTemplate: templates.host ?? 'https://{host}',
    seriesStartPage: String(defaults.seriesStartPage ?? 1),
    seriesEndPage: String(defaults.seriesEndPage ?? 10),
    epgTemplate: defaults.epgTemplate ?? '',
  };
}

function fromEditor(row) {
  const hosts = row.hostsText
    .split(/\r?\n/)
    .map(item => item.trim())
    .filter(Boolean);
  const migrationEntries = String(row.hostMigrationsText ?? '')
    .split(/\r?\n/)
    .map(line => line.trim())
    .filter(Boolean)
    .map(line => {
      const parts = line.split(/\s+->\s+/);
      if (parts.length !== 2 || !parts[0] || !parts[1]) {
        throw new Error('Use one host migration per line: old URL -> new URL');
      }
      return parts;
    });
  if (new Set(migrationEntries.map(([before]) => before)).size !== migrationEntries.length) {
    throw new Error('Host migration origins must be unique.');
  }
  const hostMigrations = Object.fromEntries(migrationEntries);
  const order = Number.parseInt(row.order, 10);
  const seriesStartPage = Number.parseInt(row.seriesStartPage, 10);
  const seriesEndPage = Number.parseInt(row.seriesEndPage, 10);
  if (!row.id.trim() || !row.name.trim()) {
    throw new Error('Provider id and name are required.');
  }
  if (!['templated_m3u', 'xtream_api'].includes(row.type)) {
    throw new Error('Provider type is invalid.');
  }
  const templates = row.type === 'xtream_api'
    ? { host: row.hostTemplate.trim() || 'https://{host}' }
    : {
        live: row.liveTemplate.trim(),
        movies: row.moviesTemplate.trim(),
        series: row.seriesTemplate.trim(),
      };
  return {
    id: row.id.trim().toLowerCase(),
    name: row.name.trim(),
    type: row.type,
    enabled: row.enabled !== false,
    order: Number.isFinite(order) ? order : 10,
    hosts,
    templates,
    defaults: {
      ...row.extraDefaults,
      hostMigrations,
      seriesStartPage: Number.isFinite(seriesStartPage) ? seriesStartPage : 1,
      seriesEndPage: Number.isFinite(seriesEndPage) ? seriesEndPage : 10,
      epgTemplate: row.epgTemplate.trim(),
    },
  };
}

export default function ProvidersPanel({ request, households }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [published, setPublished] = useState(null);
  const [history, setHistory] = useState([]);
  const [rows, setRows] = useState([]);
  const [assignMode, setAssignMode] = useState('all');
  const [assignedHouseholds, setAssignedHouseholds] = useState([]);
  const [reviewRows, setReviewRows] = useState([]);
  const [hostChecks, setHostChecks] = useState([]);

  async function load() {
    const result = await request('/api/admin/live-tv/providers');
    setPublished(result.published ?? null);
    setHistory(Array.isArray(result.history) ? result.history : []);
    const source = result.draft ?? result.published ?? null;
    if (source) {
      const providerRows = Array.isArray(source.providers)
        ? source.providers.map(toEditor)
        : [];
      setRows(providerRows.length ? providerRows : [defaultProvider()]);
      setAssignMode(source.assignments?.mode === 'households' ? 'households' : 'all');
      setAssignedHouseholds(Array.isArray(source.assignments?.householdIds) ? source.assignments.householdIds : []);
      setReviewRows(Array.isArray(source.destinationReview) ? source.destinationReview : []);
    } else {
      setRows([defaultProvider()]);
      setAssignMode('all');
      setAssignedHouseholds([]);
      setReviewRows([]);
    }
  }

  useEffect(() => {
    let active = true;
    load().catch(exception => {
      if (active) setError(exception.message);
    });
    return () => {
      active = false;
    };
  }, []);

  function buildPayload() {
    const providers = rows.map(fromEditor);
    return {
      providers,
      assignments: assignMode === 'households'
        ? { mode: 'households', householdIds: assignedHouseholds }
        : { mode: 'all', householdIds: [] },
      destinationReview: reviewRows,
    };
  }

  async function runAction(action, extra = {}) {
    setBusy(true);
    setError('');
    try {
      const result = await request('/api/admin/live-tv/providers', {
        method: 'POST',
        body: JSON.stringify({ action, ...(action === 'rollback' ? {} : buildPayload()), ...extra }),
      });
      if (action !== 'validate') {
        await load();
      }
      return result;
    } catch (exception) {
      setError(exception.message);
      return null;
    } finally {
      setBusy(false);
    }
  }

  async function validateDraft() {
    const result = await runAction('validate');
    if (result?.destinationChanges) {
      setReviewRows(
        result.destinationChanges.map(change => ({
          providerId: change.providerId,
          beforeHost: change.beforeHost,
          afterHost: change.afterHost,
          reason: change.reason ?? 'Reviewed by admin.',
        })),
      );
    }
  }

  async function checkHosts(force = false) {
    const hosts = rows
      .flatMap(row => row.hostsText.split(/\r?\n/))
      .map(item => item.trim())
      .filter(Boolean);
    if (!hosts.length) {
      setHostChecks([]);
      return;
    }
    setBusy(true);
    setError('');
    try {
      const result = await request('/api/admin/live-tv/providers', {
        method: 'POST',
        body: JSON.stringify({ action: 'host_check', hosts, force }),
      });
      setHostChecks(Array.isArray(result.checks) ? result.checks : []);
    } catch (exception) {
      setError(exception.message);
    } finally {
      setBusy(false);
    }
  }

  function addProvider() {
    setRows(current => [...current, defaultProvider()]);
  }

  function updateProvider(index, key, value) {
    setRows(current => current.map((row, rowIndex) => {
      if (rowIndex !== index) {
        return row;
      }
      return { ...row, [key]: value };
    }));
  }

  function removeProvider(index) {
    setRows(current => current.filter((_, rowIndex) => rowIndex !== index));
  }

  return (
    <div className="page-stack">
      <section className="panel">
        <h2>Provider catalog publication</h2>
        <p>Shared catalog is published once and applied to assigned households/devices. Household credentials remain private.</p>
        {error && <div role="alert" className="error">{error}</div>}
        <div className="inline-fields">
          <label>
            Assignment scope
            <select value={assignMode} onChange={event => setAssignMode(event.target.value)}>
              <option value="all">All households (recommended)</option>
              <option value="households">Selected households</option>
            </select>
          </label>
          <label>
            Published revision
            <input readOnly value={published?.revision ?? 'Not published'} />
          </label>
        </div>
        {assignMode === 'households' && (
          <label>
            Assigned households
            <select
              multiple
              value={assignedHouseholds}
              onChange={event =>
                setAssignedHouseholds(
                  Array.from(event.target.selectedOptions).map(option => option.value),
                )
              }
            >
              {households.map(household => (
                <option key={household.id} value={household.id}>{household.name}</option>
              ))}
            </select>
          </label>
        )}
        <div className="device-actions">
          <button type="button" className="secondary" disabled={busy} onClick={() => runAction('save_draft')}>
            Save draft
          </button>
          <button type="button" className="secondary" disabled={busy} onClick={validateDraft}>
            Validate draft
          </button>
          <button type="button" disabled={busy} onClick={() => runAction('publish')}>
            Publish revision
          </button>
          <button type="button" className="secondary" disabled={busy} onClick={() => checkHosts(false)}>
            Check hosts
          </button>
          <button type="button" className="secondary" disabled={busy} onClick={() => checkHosts(true)}>
            Recheck hosts
          </button>
        </div>
      </section>

      <section className="panel">
        <h2>Provider definitions</h2>
        <p>Define hosts, endpoint templates, default EPG strategy, and order. Infolink series range and XC XMLTV behavior are controlled here.</p>
        {rows.map((row, index) => (
          <article key={`${row.id}-${index}`} className="source-card">
            <div className="inline-fields">
              <label>Provider ID<input value={row.id} onChange={event => updateProvider(index, 'id', event.target.value)} /></label>
              <label>Name<input value={row.name} onChange={event => updateProvider(index, 'name', event.target.value)} /></label>
              <label>
                Type
                <select value={row.type} onChange={event => updateProvider(index, 'type', event.target.value)}>
                  <option value="templated_m3u">Templated M3U</option>
                  <option value="xtream_api">Xtream API</option>
                </select>
              </label>
              <label>Order<input value={row.order} onChange={event => updateProvider(index, 'order', event.target.value)} /></label>
            </div>
            <label>Provider base URLs (one per line; include http:// or https://)
              <textarea rows={3} value={row.hostsText} onChange={event => updateProvider(index, 'hostsText', event.target.value)} />
            </label>
            {row.type === 'xtream_api' ? (
              <label>Host template
                <input value={row.hostTemplate} onChange={event => updateProvider(index, 'hostTemplate', event.target.value)} />
              </label>
            ) : (
              <div className="inline-fields">
                <label>Live template<input value={row.liveTemplate} onChange={event => updateProvider(index, 'liveTemplate', event.target.value)} /></label>
                <label>Movies template<input value={row.moviesTemplate} onChange={event => updateProvider(index, 'moviesTemplate', event.target.value)} /></label>
                <label>Series template<input value={row.seriesTemplate} onChange={event => updateProvider(index, 'seriesTemplate', event.target.value)} /></label>
                <label>Series start page<input value={row.seriesStartPage} onChange={event => updateProvider(index, 'seriesStartPage', event.target.value)} /></label>
                <label>Series end page<input value={row.seriesEndPage} onChange={event => updateProvider(index, 'seriesEndPage', event.target.value)} /></label>
              </div>
            )}
            <label>Default/derived EPG template
              <input value={row.epgTemplate} onChange={event => updateProvider(index, 'epgTemplate', event.target.value)} />
            </label>
            <label>Approved host migrations (optional)
              <textarea
                rows={3}
                placeholder="https://old.example -> https://new.example"
                value={row.hostMigrationsText}
                onChange={event => updateProvider(
                  index, 'hostMigrationsText', event.target.value
                )}
              />
            </label>
            <p>
              Credentials move only through explicitly published mappings.
              Keep earlier mappings when adding another replacement.
              Update the selectable host list separately.
            </p>
            <label className="ack-option">
              <input type="checkbox" checked={row.enabled !== false} onChange={event => updateProvider(index, 'enabled', event.target.checked)} />
              Enabled
            </label>
            <button type="button" className="secondary" onClick={() => removeProvider(index)}>Remove</button>
          </article>
        ))}
        <button type="button" className="secondary" onClick={addProvider}>Add provider</button>
      </section>

      <section className="panel">
        <h2>Destination-change review</h2>
        <p>Before domain migration, record the review entries below and publish.</p>
        {reviewRows.length === 0 ? (
          <p className="empty">No destination changes recorded.</p>
        ) : (
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
                  <th>Provider</th>
                  <th>From</th>
                  <th>To</th>
                  <th>Reason</th>
                </tr>
              </thead>
              <tbody>
                {reviewRows.map((row, index) => (
                  <tr key={`${row.providerId}-${index}`}>
                    <td>{row.providerId}</td>
                    <td>{row.beforeHost || '—'}</td>
                    <td>{row.afterHost || '—'}</td>
                    <td>{row.reason || 'Reviewed'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="panel">
        <h2>Host status checks</h2>
        {hostChecks.length === 0 ? (
          <p className="empty">Run host checks to see provider reachability.</p>
        ) : (
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
                  <th>Host</th>
                  <th>Status</th>
                  <th>HTTP</th>
                  <th>Detail</th>
                  <th>Checked</th>
                </tr>
              </thead>
              <tbody>
                {hostChecks.map(check => (
                  <tr key={check.host}>
                    <td>{check.host}</td>
                    <td>{check.status}</td>
                    <td>{check.httpStatus ?? '—'}</td>
                    <td>{check.detail ?? '—'}</td>
                    <td>{check.checkedAtUtc ? new Date(check.checkedAtUtc).toLocaleString() : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="panel">
        <h2>Published history</h2>
        {history.length === 0 ? (
          <p className="empty">No published revisions.</p>
        ) : (
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
                  <th>Revision</th>
                  <th>Published</th>
                  <th>Provider count</th>
                  <th>Action</th>
                </tr>
              </thead>
              <tbody>
                {history.map(item => (
                  <tr key={item.revision}>
                    <td>{item.revision}</td>
                    <td>{item.publishedAtUtc ? new Date(item.publishedAtUtc).toLocaleString() : 'Not recorded'}</td>
                    <td>{Array.isArray(item.providers) ? item.providers.length : 0}</td>
                    <td>
                      <button type="button" className="secondary" disabled={busy} onClick={() => runAction('rollback', { targetRevision: item.revision })}>
                        Roll back to this
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
