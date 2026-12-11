const express = require('express');
const { Pool } = require('pg');
const jwt = require('jsonwebtoken');
const BOT = process.env.BOT_TOKEN, SECRET = process.env.JWT_SECRET || 'change-me';
const pool = new Pool({ connectionString: process.env.DATABASE_URL, ssl: { rejectUnauthorized: false } });
const app = express();
app.use(express.json({ limit: '2mb' }));

const tg = (m, b) => fetch(`https://api.telegram.org/bot${BOT}/${m}`, {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(b) }).then(r => r.json());
const norm = p => { let d = String(p).replace(/\D/g, ''); if (d.startsWith('00')) d = d.slice(2); if (d.startsWith('0')) d = '964' + d.slice(1); return d; };

(async () => {
  await pool.query(`create table if not exists chats(phone text primary key, chat_id bigint not null);
    create table if not exists otps(phone text primary key, code text, exp bigint);
    create table if not exists docs(phone text, col text, id text, data jsonb, primary key(phone,col,id));`);
  poll();
})();

async function poll() {
  let off = 0;
  for (;;) {
    try {
      const r = await tg('getUpdates', { offset: off, timeout: 30 });
      for (const u of r.result || []) {
        off = u.update_id + 1;
        const m = u.message; if (!m) continue;
        if (m.contact && m.contact.user_id === m.from.id) {
          await pool.query('insert into chats(phone,chat_id) values($1,$2) on conflict(phone) do update set chat_id=$2', [norm(m.contact.phone_number), m.chat.id]);
          await tg('sendMessage', { chat_id: m.chat.id, text: '✅ تم ربط رقمك. ارجع للتطبيق واطلب رمز الدخول.', reply_markup: { remove_keyboard: true } });
        } else {
          await tg('sendMessage', { chat_id: m.chat.id, text: 'اضغط الزر لمشاركة رقمك وربطه بالتطبيق',
            reply_markup: { keyboard: [[{ text: '📱 مشاركة رقمي', request_contact: true }]], resize_keyboard: true, one_time_keyboard: true } });
        }
      }
    } catch (e) { await new Promise(r => setTimeout(r, 3000)); }
  }
}

app.get('/', (_, res) => res.send('ok'));

app.post('/otp/request', async (req, res) => {
  const phone = norm(req.body.phone || '');
  const c = await pool.query('select chat_id from chats where phone=$1', [phone]);
  if (!c.rows.length) return res.status(404).json({ error: 'not_linked' });
  const code = String(Math.floor(100000 + Math.random() * 900000));
  await pool.query('insert into otps(phone,code,exp) values($1,$2,$3) on conflict(phone) do update set code=$2, exp=$3', [phone, code, Date.now() + 5 * 60000]);
  await tg('sendMessage', { chat_id: c.rows[0].chat_id, text: `رمز الدخول إلى تطبيق الكاشير: ${code}\nصالح 5 دقائق.` });
  res.json({ ok: true });
});

app.post('/otp/verify', async (req, res) => {
  const phone = norm(req.body.phone || '');
  const o = await pool.query('select code,exp from otps where phone=$1', [phone]);
  if (!o.rows.length || o.rows[0].code !== String(req.body.code) || Number(o.rows[0].exp) < Date.now())
    return res.status(400).json({ error: 'bad_code' });
  await pool.query('delete from otps where phone=$1', [phone]);
  res.json({ token: jwt.sign({ phone }, SECRET, { expiresIn: '365d' }) });
});

const auth = (req, res, next) => {
  try { req.phone = jwt.verify((req.headers.authorization || '').replace('Bearer ', ''), SECRET).phone; next(); }
  catch { res.status(401).json({ error: 'unauthorized' }); }
};

app.get('/c/:col', auth, async (req, res) => {
  const r = await pool.query('select id,data from docs where phone=$1 and col=$2', [req.phone, req.params.col]);
  res.json(r.rows.map(x => ({ ...x.data, id: x.id })));
});
app.put('/c/:col/:id', auth, async (req, res) => {
  await pool.query('insert into docs(phone,col,id,data) values($1,$2,$3,$4) on conflict(phone,col,id) do update set data=$4',
    [req.phone, req.params.col, req.params.id, req.body]);
  res.json({ ok: true });
});
app.delete('/c/:col/:id', auth, async (req, res) => {
  await pool.query('delete from docs where phone=$1 and col=$2 and id=$3', [req.phone, req.params.col, req.params.id]);
  res.json({ ok: true });
});

app.listen(process.env.PORT || 3000);
