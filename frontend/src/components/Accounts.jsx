import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { fetchAll } from '../paging'
import { useI18n } from '../i18n'
import { accountName } from '../format'
import AccountImport from './AccountImport'
import ErrorBox from './ErrorBox'

// Plan de cuentas de la empresa + alta de subcuentas
//   readOnly → empresa demo ajena: se oculta el formulario de alta
export default function Accounts({ company, readOnly }) {
  const { t, language } = useI18n()
  const [accounts, setAccounts] = useState([])
  const [filter, setFilter] = useState('')
  const [form, setForm] = useState({ account_no: '', name: '', name_en: '' })
  const [error, setError] = useState('')

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  // Por páginas: una empresa importada puede pasar de 1.000 cuentas (352 del PGC + sus subcuentas)
  const read = () => fetchAll(() => supabase
    .from('gl_accounts')
    .select('id, account_no, name, name_en, account_type, account_category')
    .eq('company_id', company.id)
    .order('account_no'))
  function show({ data, error }) {
    if (error) setError(error.message)
    else setAccounts(data)
  }
  const load = () => read().then(show)

  useEffect(() => { load() }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- load solo depende de la empresa

  async function create(e) {
    e.preventDefault()
    setError('')
    const { error } = await supabase.rpc('create_posting_account', {
      p_company: company.id,
      p_account_no: form.account_no,
      p_name: form.name,
      p_name_en: form.name_en || null,
    })
    if (error) return setError(error.message)
    setForm({ account_no: '', name: '', name_en: '' })
    setFilter(form.account_no.slice(0, 3))   // muestra la cuenta recién creada
    load()
  }

  // Filtro: por número que empiece igual o por texto dentro del nombre
  const f = filter.trim().toLowerCase()
  const visible = accounts.filter((a) =>
    !f || a.account_no.startsWith(f) || accountName(a, language).toLowerCase().includes(f))

  const change = (field) => (e) => setForm({ ...form, [field]: e.target.value })

  return (
    <>
      {!readOnly && (
        <form onSubmit={create} className="tarjeta">

          <h2>{t('newAccount')}</h2>
          <p className="ayuda">{t('newAccountHelp').replace('{n}', company.posting_account_digits)}</p>
          <input placeholder={t('accountNo')} value={form.account_no} inputMode="numeric"
                 maxLength={company.posting_account_digits} onChange={change('account_no')} required />
          <input placeholder={t('accountNameEs')} value={form.name} onChange={change('name')} required />
          <input placeholder={t('accountNameEn')} value={form.name_en} onChange={change('name_en')} />
          <button type="submit">{t('createAccount')}</button>
          <ErrorBox error={error} company={company} />
        </form>
      )}
      
      {!readOnly && <AccountImport company={company} onImported={load} />}

      <section className="tarjeta">
        <h2>{t('chartOfAccounts')} ({visible.length})</h2>
        <input placeholder={t('searchAccount')} value={filter} onChange={(e) => setFilter(e.target.value)} />
        <ul className="cuentas">
          {visible.map((a) => (
            <li key={a.id} className={a.account_type === 'posting' ? 'subcuenta' : `nivel-${Math.min(a.account_no.length, 4)}`}>
              <span className="codigo">{a.account_no}</span>
              <span>{accountName(a, language)}</span>
            </li>
          ))}
        </ul>
      </section>
    </>
  )
}