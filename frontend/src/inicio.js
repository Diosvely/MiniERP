// v0.69.0 · Inicio tras entrar: las acciones en tarjetas y las iniciales de cada empresa

// Iniciales para la ficha de la empresa («Taller Atlántico SL (ficticia)» → «TA»): sin paréntesis ni forma jurídica
export function companyInitials(name) {
  return (name ?? '').replace(/\(.*?\)/g, '').split(/\s+/)
    .filter((w) => w && !/^(S\.?L\.?U?\.?|S\.?A\.?|de|del|la|y)$/i.test(w))
    .slice(0, 2).map((w) => w[0].toUpperCase()).join('')
}

// Qué acciones salen y en qué orden. Un invitado no ve ninguna; las del propietario van al final.
export function homeActions({ isGuest, isOwner, canCreate, hasProfile, importShow, synthetic, cases }) {
  if (isGuest) return []
  return [
    { key: 'create', color: 'c0', show: true, limit: !canCreate && hasProfile },
    { key: 'synthetic', color: 'c1', show: Boolean(importShow && synthetic) },
    { key: 'case', color: 'c2', show: Boolean(canCreate && cases) },
    { key: 'import', color: 'c3', show: Boolean(importShow) },
    { key: 'share', color: 'c4', show: Boolean(isOwner), owner: true },
    { key: 'usage', color: 'c5', show: Boolean(isOwner), owner: true },
  ].filter((a) => a.show)
}
