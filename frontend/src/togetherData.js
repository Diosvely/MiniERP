import { ask, loadStatement } from './report3d'

// v1.4.0 · Los tres informes de un año entero (ADR 0115)
export const loadTogether = ({ company, year, drafts }) => Promise.all([
  loadStatement('balance', { company, year, drafts })(), loadStatement('pyg', { company, year, drafts })(),
  ask('cash_flow_check', { p_company: company.id, p_year: Number(year), p_drafts: drafts }),
]).then(([balance, pyg, check]) => ({ balance, pyg, check }))
