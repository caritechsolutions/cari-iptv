<div class="page-header flex justify-between items-center">
    <div>
        <h1 class="page-title">Site Keys</h1>
        <p class="page-subtitle">Keys that let a site box (hotel head-end) read the channel list and guide data. One key per site.</p>
    </div>
    <div class="header-actions">
        <button type="button" class="btn btn-primary" onclick="openAddModal()">
            <i class="lucide-plus"></i> New Site Key
        </button>
    </div>
</div>

<?php if (!empty($loadError)): ?>
    <div class="card mb-3"><div class="card-body" style="color: var(--danger);"><?= htmlspecialchars($loadError) ?></div></div>
<?php endif; ?>

<div class="card">
    <div class="card-body p-0">
        <?php if (!empty($keys)): ?>
            <div class="table-responsive">
                <table class="data-table">
                    <thead>
                        <tr>
                            <th>Site</th>
                            <th>Key</th>
                            <th class="text-center">Status</th>
                            <th>Last used (UTC)</th>
                            <th>From</th>
                            <th>Created</th>
                            <th class="text-right" width="200">Actions</th>
                        </tr>
                    </thead>
                    <tbody>
                        <?php foreach ($keys as $k): ?>
                            <tr id="key-row-<?= (int) $k['id'] ?>">
                                <td><strong><?= htmlspecialchars($k['name']) ?></strong></td>
                                <td><code><?= htmlspecialchars($k['key_prefix']) ?>&hellip;</code></td>
                                <td class="text-center">
                                    <span class="badge <?= $k['is_active'] ? 'badge-success' : 'badge-danger' ?>" id="key-status-<?= (int) $k['id'] ?>"><?= $k['is_active'] ? 'Active' : 'Revoked' ?></span>
                                </td>
                                <td class="text-muted"><?= $k['last_used_at'] ? htmlspecialchars($k['last_used_at']) : 'Never' ?></td>
                                <td class="text-muted"><?= $k['last_used_ip'] ? htmlspecialchars($k['last_used_ip']) : '&ndash;' ?></td>
                                <td class="text-muted"><?= htmlspecialchars($k['created_at']) ?></td>
                                <td class="text-right">
                                    <button type="button" class="btn btn-secondary btn-sm" id="key-toggle-<?= (int) $k['id'] ?>" onclick="toggleKey(<?= (int) $k['id'] ?>)"><?= $k['is_active'] ? 'Revoke' : 'Enable' ?></button>
                                    <button type="button" class="btn btn-danger btn-sm" data-name="<?= htmlspecialchars($k['name'], ENT_QUOTES) ?>" onclick="openDeleteModal(<?= (int) $k['id'] ?>, this.dataset.name)">Delete</button>
                                </td>
                            </tr>
                        <?php endforeach; ?>
                    </tbody>
                </table>
            </div>
        <?php else: ?>
            <div style="padding: 3rem; text-align: center; color: var(--text-muted);">
                No site keys yet. Create one for each site that needs guide data.
            </div>
        <?php endif; ?>
    </div>
</div>

<!-- New key -->
<div class="modal-overlay" id="addModal" style="display: none;">
    <div class="modal-content">
        <div class="modal-header">
            <h3>New Site Key</h3>
            <button type="button" class="modal-close" onclick="closeModals()">&times;</button>
        </div>
        <div class="modal-body">
            <div class="form-group">
                <label class="form-label" for="keyName">Site name <span class="required">*</span></label>
                <input type="text" id="keyName" class="form-input" maxlength="100" placeholder="e.g. Worthing Court">
            </div>
        </div>
        <div class="modal-footer">
            <button type="button" class="btn btn-secondary" onclick="closeModals()">Cancel</button>
            <button type="button" class="btn btn-primary" id="createBtn" onclick="createKey()"><i class="lucide-key"></i> Create Key</button>
        </div>
    </div>
</div>

<!-- Key shown once -->
<div class="modal-overlay" id="shownModal" style="display: none;">
    <div class="modal-content">
        <div class="modal-header">
            <h3>Key for <span id="shownName"></span></h3>
        </div>
        <div class="modal-body">
            <p>Copy this key now and put it on the site box. It is not stored here and cannot be shown again.</p>
            <input type="text" id="shownKey" class="form-input" readonly onclick="this.select()" style="font-family: monospace;">
        </div>
        <div class="modal-footer">
            <button type="button" class="btn btn-secondary" onclick="copyKey()"><i class="lucide-copy"></i> Copy</button>
            <button type="button" class="btn btn-primary" onclick="location.reload()">Done</button>
        </div>
    </div>
</div>

<!-- Delete -->
<div class="modal-overlay" id="deleteModal" style="display: none;">
    <div class="modal-content">
        <div class="modal-header">
            <h3>Delete Site Key</h3>
            <button type="button" class="modal-close" onclick="closeModals()">&times;</button>
        </div>
        <div class="modal-body">
            <p>Delete the key for "<strong id="deleteName"></strong>"? That site will stop receiving guide updates until it is given a new key.</p>
        </div>
        <div class="modal-footer">
            <button type="button" class="btn btn-secondary" onclick="closeModals()">Cancel</button>
            <button type="button" class="btn btn-danger" onclick="deleteKey()">Delete</button>
        </div>
    </div>
</div>

<style>
.required { color: var(--danger); }
.data-table td { vertical-align: middle; }
.modal-overlay {
    position: fixed;
    top: 0;
    left: 0;
    right: 0;
    bottom: 0;
    background: rgba(0, 0, 0, 0.85);
    display: flex;
    align-items: center;
    justify-content: center;
    z-index: 9999;
    padding: 1rem;
}

.modal-content {
    background: var(--bg-card);
    border-radius: 12px;
    max-width: 520px;
    width: 100%;
    max-height: 90vh;
    overflow: hidden;
    box-shadow: 0 25px 50px -12px rgba(0, 0, 0, 0.5);
    border: 1px solid rgba(255, 255, 255, 0.1);
}

.modal-header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 1rem 1.5rem;
    border-bottom: 1px solid var(--border-color);
}

.modal-header h3 {
    margin: 0;
    font-size: 1.1rem;
}

.modal-close {
    background: none;
    border: none;
    font-size: 1.5rem;
    cursor: pointer;
    color: var(--text-muted);
    padding: 0;
    line-height: 1;
}

.modal-close:hover {
    color: var(--text-primary);
}

.modal-body {
    padding: 1.5rem;
    max-height: 70vh;
    overflow-y: auto;
}

.modal-footer {
    display: flex;
    gap: 0.5rem;
    justify-content: flex-end;
    padding: 1rem 1.5rem;
    border-top: 1px solid var(--border-color);
}

/* Toast */
.toast {
    position: fixed;
    top: 80px;
    right: 1.5rem;
    padding: 0.875rem 1.25rem;
    border-radius: 8px;
    color: white;
    font-size: 0.875rem;
    font-weight: 500;
    z-index: 10000;
    display: flex;
    align-items: center;
    gap: 0.5rem;
    box-shadow: 0 10px 25px rgba(0, 0, 0, 0.3);
    transform: translateX(120%);
    transition: transform 0.3s ease;
    max-width: 400px;
}

.toast.show {
    transform: translateX(0);
}

.toast-success {
    background: var(--success);
}

.toast-error {
    background: var(--danger);
}
</style>
</style>

<script>
const csrfToken = '<?= $csrf ?>';
let deleteId = null;

function post(url, fields) {
    return fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams(Object.assign({ _token: csrfToken }, fields || {})).toString()
    }).then(r => r.json());
}

function openAddModal() {
    document.getElementById('keyName').value = '';
    document.getElementById('addModal').style.display = 'flex';
    document.getElementById('keyName').focus();
}

function closeModals() {
    ['addModal', 'deleteModal'].forEach(id => document.getElementById(id).style.display = 'none');
}

function createKey() {
    const name = document.getElementById('keyName').value.trim();
    if (!name) { showToast('Enter the site name.', 'error'); return; }
    const btn = document.getElementById('createBtn');
    btn.disabled = true;
    post('/admin/site-keys/store', { name: name })
        .then(data => {
            btn.disabled = false;
            if (!data.success) { showToast(data.message || 'Could not create the key.', 'error'); return; }
            closeModals();
            document.getElementById('shownName').textContent = data.name;
            document.getElementById('shownKey').value = data.key;
            document.getElementById('shownModal').style.display = 'flex';
        })
        .catch(() => { btn.disabled = false; showToast('Network error. Please try again.', 'error'); });
}

function copyKey() {
    const el = document.getElementById('shownKey');
    el.select();
    const done = () => showToast('Key copied.', 'success');
    if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(el.value).then(done, () => { document.execCommand('copy'); done(); });
    else { document.execCommand('copy'); done(); }
}

function toggleKey(id) {
    post('/admin/site-keys/' + id + '/toggle')
        .then(data => {
            if (!data.success) { showToast(data.message || 'Could not update the key.', 'error'); return; }
            const badge = document.getElementById('key-status-' + id);
            badge.className = 'badge ' + (data.is_active ? 'badge-success' : 'badge-danger');
            badge.textContent = data.is_active ? 'Active' : 'Revoked';
            document.getElementById('key-toggle-' + id).textContent = data.is_active ? 'Revoke' : 'Enable';
            showToast(data.is_active ? 'Key enabled.' : 'Key revoked.', 'success');
        })
        .catch(() => showToast('Network error.', 'error'));
}

function openDeleteModal(id, name) {
    deleteId = id;
    document.getElementById('deleteName').textContent = name;
    document.getElementById('deleteModal').style.display = 'flex';
}

function deleteKey() {
    post('/admin/site-keys/' + deleteId + '/delete')
        .then(data => {
            closeModals();
            if (!data.success) { showToast(data.message || 'Could not delete the key.', 'error'); return; }
            const row = document.getElementById('key-row-' + deleteId);
            if (row) row.remove();
            showToast('Key deleted.', 'success');
        })
        .catch(() => showToast('Network error.', 'error'));
}

function showToast(message, type) {
    const existing = document.querySelector('.toast');
    if (existing) existing.remove();
    const toast = document.createElement('div');
    toast.className = 'toast toast-' + type;
    toast.textContent = message;
    document.body.appendChild(toast);
    requestAnimationFrame(() => toast.classList.add('show'));
    setTimeout(() => { toast.classList.remove('show'); setTimeout(() => toast.remove(), 300); }, 3000);
}

document.getElementById('keyName').addEventListener('keydown', e => { if (e.key === 'Enter') createKey(); });
</script>
