import React, { useEffect, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';

const API_BASE_URL = (
  import.meta.env.VITE_API_BASE_URL ||
  'https://insa.tail2f49ec.ts.net/api/v1'
).replace(/\/+$/, '');
const MAX_FILE_SIZE = 100 * 1024 * 1024;
const SUBJECTS = [
  'Biology',
  'Chemistry',
  'English',
  'Mathematics',
  'Physics',
];

function normalizePhone(value) {
  const phone = value.trim().replace(/[\s()-]/g, '');
  if (/^09\d{8}$/.test(phone)) return `+251${phone.slice(1)}`;
  if (/^9\d{8}$/.test(phone)) return `+251${phone}`;
  return phone;
}

async function readJson(response) {
  const result = await response.json().catch(() => null);
  if (!response.ok) {
    throw new Error(result?.message || 'The request could not be completed.');
  }
  return result?.data;
}

function App() {
  const [session, setSession] = useState(null);
  const [paymentSettings, setPaymentSettings] = useState(null);
  const [guestSettings, setGuestSettings] = useState(null);
  const [settingsBusy, setSettingsBusy] = useState(false);
  const [settingsMessage, setSettingsMessage] = useState('');
  const [guestSettingsBusy, setGuestSettingsBusy] = useState(false);
  const [guestSettingsMessage, setGuestSettingsMessage] = useState('');
  const [phone, setPhone] = useState('');
  const [password, setPassword] = useState('');
  const [loginBusy, setLoginBusy] = useState(false);
  const [loginError, setLoginError] = useState('');
  const [title, setTitle] = useState('');
  const [subject, setSubject] = useState('Mathematics');
  const [grade, setGrade] = useState('12');
  const [file, setFile] = useState(null);
  const fileInputRef = useRef(null);
  const [uploadState, setUploadState] = useState('idle');
  const [uploadProgress, setUploadProgress] = useState(0);
  const [uploadError, setUploadError] = useState('');
  const [uploadedDocument, setUploadedDocument] = useState(null);

  async function signIn(event) {
    event.preventDefault();
    setLoginBusy(true);
    setLoginError('');
    try {
      const response = await fetch(`${API_BASE_URL}/auth/login`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ phone: normalizePhone(phone), password }),
      });
      const data = await readJson(response);
      if (!['ADMIN', 'CONTENT_MANAGER'].includes(data?.user?.role)) {
        throw new Error('This account does not have permission to upload files.');
      }
      setSession({
        accessToken: data.accessToken,
        userName: data.user.name,
        userRole: data.user.role,
      });
      setPassword('');
    } catch (error) {
      setLoginError(error.message);
    } finally {
      setLoginBusy(false);
    }
  }

  useEffect(() => {
    if (!session || session.userRole !== 'ADMIN') return;
    let active = true;
    const headers = { Authorization: `Bearer ${session.accessToken}` };
    Promise.all([
      fetch(`${API_BASE_URL}/admin/payment-settings`, { headers }).then(readJson),
      fetch(`${API_BASE_URL}/admin/guest-access-settings`, { headers }).then(readJson),
    ])
      .then(([payments, guests]) => {
        if (active) {
          setPaymentSettings(payments);
          setGuestSettings(guests);
        }
      })
      .catch((error) => {
        if (active) setSettingsMessage(error.message);
      });
    return () => { active = false; };
  }, [session]);

  async function savePaymentSetting(enabled) {
    if (!session || settingsBusy) return;
    setSettingsBusy(true);
    setSettingsMessage('');
    try {
      const response = await fetch(`${API_BASE_URL}/admin/payment-settings`, {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${session.accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ paymentRequired: enabled }),
      });
      const settings = await readJson(response);
      setPaymentSettings(settings);
      setSettingsMessage(
        enabled
          ? 'Payment is required for new accounts.'
          : 'Payment is off. Students awaiting payment can now sign in.',
      );
    } catch (error) {
      setSettingsMessage(error.message);
    } finally {
      setSettingsBusy(false);
    }
  }

  async function saveGuestSettings(event) {
    event.preventDefault();
    if (!session || !guestSettings || guestSettingsBusy) return;
    setGuestSettingsBusy(true);
    setGuestSettingsMessage('');
    try {
      const response = await fetch(`${API_BASE_URL}/admin/guest-access-settings`, {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${session.accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(guestSettings),
      });
      setGuestSettings(await readJson(response));
      setGuestSettingsMessage('Guest access settings saved.');
    } catch (error) {
      setGuestSettingsMessage(error.message);
    } finally {
      setGuestSettingsBusy(false);
    }
  }

  function updateGuestSetting(name, value) {
    setGuestSettings((current) => ({
      ...current,
      [name]: value,
    }));
  }

  function chooseFile(event) {
    const selected = event.target.files?.[0] || null;
    setUploadError('');
    setUploadedDocument(null);
    setUploadState('idle');
    if (!selected) {
      setFile(null);
      return;
    }
    if (!selected.name.toLowerCase().endsWith('.pdf')) {
      setFile(null);
      setUploadError('Choose a PDF file.');
      event.target.value = '';
      return;
    }
    if (selected.size > MAX_FILE_SIZE) {
      setFile(null);
      setUploadError('The file is larger than the 100 MB limit.');
      event.target.value = '';
      return;
    }
    setFile(selected);
  }

  function uploadFile(event) {
    event.preventDefault();
    setUploadError('');
    setUploadedDocument(null);
    if (!file) {
      setUploadError('Choose a PDF before uploading.');
      return;
    }

    setUploadState('uploading');
    setUploadProgress(0);
    const request = new XMLHttpRequest();
    request.open('POST', `${API_BASE_URL}/admin/materials`);
    request.setRequestHeader(
      'Authorization',
      `Bearer ${session.accessToken}`,
    );
    request.setRequestHeader('Content-Type', 'application/pdf');
    request.setRequestHeader('X-Material-Title', encodeURIComponent(title.trim()));
    request.setRequestHeader('X-Material-Subject', encodeURIComponent(subject));
    request.setRequestHeader('X-Material-Grade', grade);
    request.setRequestHeader(
      'X-Material-Filename',
      encodeURIComponent(file.name),
    );
    request.upload.onprogress = (progressEvent) => {
      if (progressEvent.lengthComputable) {
        setUploadProgress(
          Math.round((progressEvent.loaded / progressEvent.total) * 100),
        );
      }
    };
    request.onload = () => {
      let response;
      try {
        response = JSON.parse(request.responseText);
      } catch {
        response = null;
      }
      if (request.status >= 200 && request.status < 300 && response?.success) {
        setUploadedDocument(response.data);
        setUploadState('success');
        setUploadProgress(100);
        setFile(null);
        if (fileInputRef.current) {
          fileInputRef.current.value = '';
        }
        return;
      }
      setUploadError(
        response?.message ||
          (request.status === 401
            ? 'Your session expired. Sign in again to continue.'
            : 'The PDF could not be uploaded. Please try again.'),
      );
      setUploadState('error');
      if (request.status === 401) {
        setLoginError('Your session expired. Sign in again to continue.');
        setSession(null);
      }
    };
    request.onerror = () => {
      setUploadError('Could not reach the API. Check the server and try again.');
      setUploadState('error');
    };
    request.onabort = () => {
      setUploadError('Upload was cancelled.');
      setUploadState('error');
    };
    request.send(file);
  }

  if (!session) {
    return (
      <main className="login-layout">
        <section className="login-card">
          <Brand />
          <p className="eyebrow">STAFF ACCESS</p>
          <h1>Sign in to your content library</h1>
          <p className="intro">
            Upload Grade 9–12 textbook PDFs directly to the student library,
            replacing the Telegram textbook upload flow.
          </p>
          <form onSubmit={signIn} className="login-form">
            <label>
              Phone number
              <input
                autoComplete="username"
                inputMode="tel"
                placeholder="09XXXXXXXX or +2519XXXXXXXX"
                required
                value={phone}
                onChange={(event) => setPhone(event.target.value)}
              />
            </label>
            <label>
              Password
              <input
                autoComplete="current-password"
                type="password"
                required
                value={password}
                onChange={(event) => setPassword(event.target.value)}
              />
            </label>
            {loginError && <p className="notice error">{loginError}</p>}
            <button className="primary-button" disabled={loginBusy}>
              {loginBusy ? 'Signing in…' : 'Sign in'}
              <span aria-hidden="true">→</span>
            </button>
          </form>
          <p className="secure-note">
            <LockIcon /> Only administrators and content managers can upload.
          </p>
        </section>
        <aside className="login-aside">
          <div className="aside-orbit orbit-one" />
          <div className="aside-orbit orbit-two" />
          <span className="aside-label">EUEE PREP · CONTENT STUDIO</span>
          <div className="paper-illustration" aria-hidden="true">
            <div className="paper-icon"><PdfIcon /></div>
            <div className="paper-lines"><i /><i /><i /><i /></div>
            <span className="paper-stamp">PDF</span>
          </div>
          <h2>Make great study material easy to find.</h2>
          <p>
            Add trusted textbooks for every learner, without sending files
            through Telegram.
          </p>
          <div className="aside-bottom">A better way to prepare.</div>
        </aside>
      </main>
    );
  }

  return (
    <main className="workspace">
      <header className="topbar">
        <Brand />
        <div className="account">
          <span className="account-avatar">
            {session.userName?.slice(0, 1).toUpperCase() || 'A'}
          </span>
          <span className="account-name">{session.userName}</span>
          <button
            className="text-button"
            onClick={() => setSession(null)}
            type="button"
          >
            Sign out
          </button>
        </div>
      </header>

      <section className="content">
        {session.userRole === 'ADMIN' && (
          <>
            <section className="settings-card" aria-labelledby="payment-setting-title">
              <div>
                <p className="eyebrow">ACCOUNT ACCESS</p>
                <h2 id="payment-setting-title">Student payment</h2>
                <p className="intro">
                  Registration is always free. When on, students can pay 200 ETB
                  and submit a screenshot to @eueepre_bot to unlock the full
                  library and extended AI Tutor. When off, registered students
                  receive full access without payment.
                </p>
                {settingsMessage && (
                  <p className="settings-message" role="status">{settingsMessage}</p>
                )}
              </div>
              <label className="payment-toggle">
                <input
                  type="checkbox"
                  checked={paymentSettings?.paymentRequired || false}
                  disabled={!paymentSettings || settingsBusy}
                  onChange={(event) => savePaymentSetting(event.target.checked)}
                />
                <span>{settingsBusy ? 'Saving…' : paymentSettings?.paymentRequired ? 'Payment on' : 'Payment off'}</span>
              </label>
            </section>
            <section className="settings-card guest-settings" aria-labelledby="guest-setting-title">
              <div>
                <p className="eyebrow">TRY BEFORE SIGN-UP</p>
                <h2 id="guest-setting-title">Guest access and free limits</h2>
                <p className="intro">
                  Anonymous use is identified by an installation ID. AI and sample-exercise
                  limits are counted by the API; guest progress stays on the device.
                </p>
                {guestSettingsMessage && (
                  <p className="settings-message" role="status">{guestSettingsMessage}</p>
                )}
              </div>
              <form className="guest-settings-form" onSubmit={saveGuestSettings}>
                <label className="payment-toggle">
                  <input
                    type="checkbox"
                    checked={guestSettings?.enabled || false}
                    disabled={!guestSettings || guestSettingsBusy}
                    onChange={(event) => updateGuestSetting('enabled', event.target.checked)}
                  />
                  <span>{guestSettings?.enabled ? 'Guest access on' : 'Guest access off'}</span>
                </label>
                <div className="guest-limit-grid">
                  <label>
                    AI questions per day
                    <input type="number" min="0" max="50" required
                      value={guestSettings?.aiQuestionsPerDay ?? ''}
                      disabled={!guestSettings || guestSettingsBusy}
                      onChange={(event) => updateGuestSetting('aiQuestionsPerDay', Number(event.target.value))} />
                  </label>
                  <label>
                    Sample quizzes per day
                    <input type="number" min="0" max="10" required
                      value={guestSettings?.sampleExercisesPerDay ?? ''}
                      disabled={!guestSettings || guestSettingsBusy}
                      onChange={(event) => updateGuestSetting('sampleExercisesPerDay', Number(event.target.value))} />
                  </label>
                  <label>
                    Questions per sample quiz
                    <input type="number" min="1" max="50" required
                      value={guestSettings?.practiceQuestionLimit ?? ''}
                      disabled={!guestSettings || guestSettingsBusy}
                      onChange={(event) => updateGuestSetting('practiceQuestionLimit', Number(event.target.value))} />
                  </label>
                  <label>
                    Textbook previews
                    <input type="number" min="0" max="20" required
                      value={guestSettings?.textbookPreviewCount ?? ''}
                      disabled={!guestSettings || guestSettingsBusy}
                      onChange={(event) => updateGuestSetting('textbookPreviewCount', Number(event.target.value))} />
                  </label>
                  <label>
                    Pages per textbook preview
                    <input type="number" min="1" max="30" required
                      value={guestSettings?.textbookPreviewPages ?? ''}
                      disabled={!guestSettings || guestSettingsBusy}
                      onChange={(event) => updateGuestSetting('textbookPreviewPages', Number(event.target.value))} />
                  </label>
                </div>
                <button className="primary-button" disabled={!guestSettings || guestSettingsBusy}>
                  {guestSettingsBusy ? 'Saving…' : 'Save guest settings'}
                </button>
              </form>
            </section>
          </>
        )}
        <div className="page-heading">
          <div>
            <p className="eyebrow">CONTENT LIBRARY</p>
            <h1>Add a textbook</h1>
            <p className="intro">
              Add the same textbook details used by the Telegram uploader,
              then upload the PDF directly.
            </p>
          </div>
          <div className="heading-mark"><PdfIcon /></div>
        </div>

        <form className="upload-card" onSubmit={uploadFile}>
          <div className="form-section">
            <div className="section-title">
              <span className="step-number">01</span>
              <div>
                <h2>Textbook details</h2>
                <p>Enter the textbook title, subject, and grade.</p>
              </div>
            </div>
            <div className="form-grid">
              <label className="field full-width">
                Resource title
                <input
                  maxLength={200}
                  placeholder="e.g. Grade 12 Physics Student Textbook"
                  required
                  value={title}
                  onChange={(event) => setTitle(event.target.value)}
                />
              </label>
              <label className="field">
                Subject
                <select
                  value={subject}
                  onChange={(event) => setSubject(event.target.value)}
                >
                  {SUBJECTS.map((item) => (
                    <option key={item} value={item}>{item}</option>
                  ))}
                </select>
              </label>
              <label className="field">
                Grade
                <select
                  required
                  value={grade}
                  onChange={(event) => setGrade(event.target.value)}
                >
                  <option value="9">Grade 9</option>
                  <option value="10">Grade 10</option>
                  <option value="11">Grade 11</option>
                  <option value="12">Grade 12</option>
                </select>
              </label>
            </div>
          </div>

          <div className="form-section file-section">
            <div className="section-title">
              <span className="step-number">02</span>
              <div>
                <h2>Choose your PDF</h2>
                <p>Textbook PDF only · maximum file size 100 MB.</p>
              </div>
            </div>
            <label
              className={`drop-zone ${file ? 'has-file' : ''}`}
              onDragOver={(event) => event.preventDefault()}
              onDrop={(event) => {
                event.preventDefault();
                const droppedFile = event.dataTransfer.files?.[0];
                if (!droppedFile) return;
                const input = event.currentTarget.querySelector('input');
                const transfer = new DataTransfer();
                transfer.items.add(droppedFile);
                input.files = transfer.files;
                chooseFile({ target: input });
              }}
            >
              <input
                accept="application/pdf,.pdf"
                ref={fileInputRef}
                onChange={chooseFile}
                type="file"
              />
              <span className="upload-icon"><UploadIcon /></span>
              <span className="drop-copy">
                <strong>{file ? file.name : 'Click to browse for a PDF'}</strong>
                <span>
                  {file
                    ? `${formatBytes(file.size)} · Ready to upload`
                    : 'or drag and drop your file here'}
                </span>
              </span>
              <span className="browse-button">Browse files</span>
            </label>
          </div>

          {uploadState === 'uploading' && (
            <div className="progress-wrap" aria-live="polite">
              <div className="progress-heading">
                <span>Uploading textbook…</span>
                <span>{uploadProgress}%</span>
              </div>
              <div
                className="progress-track"
                role="progressbar"
                aria-valuenow={uploadProgress}
                aria-valuemin="0"
                aria-valuemax="100"
              >
                <span style={{ width: `${uploadProgress}%` }} />
              </div>
            </div>
          )}

          {uploadError && <p className="notice error">{uploadError}</p>}
          {uploadedDocument && (
            <div className="notice success" role="status">
              <span className="success-check">✓</span>
              <span>
                <strong>Upload complete</strong>
                <span>{uploadedDocument.title} is now in the textbook library.</span>
              </span>
              <a href={uploadedDocument.fileUrl} target="_blank" rel="noreferrer">
                View PDF
              </a>
            </div>
          )}

          <div className="form-footer">
            <span className="secure-note"><LockIcon /> Secure staff upload</span>
            <button
              className="primary-button upload-button"
              disabled={!file || uploadState === 'uploading'}
              type="submit"
            >
              {uploadState === 'uploading' ? 'Uploading…' : 'Upload textbook'}
              <span aria-hidden="true">↑</span>
            </button>
          </div>
        </form>
        <p className="footer-note">EUEE Prep · Learning resources for everyone.</p>
      </section>
    </main>
  );
}

function Brand() {
  return (
    <a className="brand" href="/" aria-label="EUEE Prep home">
      <span className="brand-symbol">E</span>
      <span className="brand-name">euee<span>prep</span></span>
    </a>
  );
}

function PdfIcon() {
  return (
    <svg viewBox="0 0 32 32" fill="none" aria-hidden="true">
      <path d="M8 3.75h10l7 7v17.5H8a2 2 0 0 1-2-2v-20a2 2 0 0 1 2-2Z" />
      <path d="M18 4v7h7M10 19h12M10 23h12" />
    </svg>
  );
}

function UploadIcon() {
  return (
    <svg viewBox="0 0 24 24" fill="none" aria-hidden="true">
      <path d="M12 15V4m0 0L8 8m4-4 4 4M5 14v4a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-4" />
    </svg>
  );
}

function LockIcon() {
  return (
    <svg viewBox="0 0 16 16" fill="none" aria-hidden="true">
      <rect x="3" y="7" width="10" height="7" rx="1.5" />
      <path d="M5.5 7V5a2.5 2.5 0 0 1 5 0v2M8 10v1.5" />
    </svg>
  );
}

function formatBytes(bytes) {
  return bytes < 1024 * 1024
    ? `${Math.max(1, Math.round(bytes / 1024))} KB`
    : `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>,
);
