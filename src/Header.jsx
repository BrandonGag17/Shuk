import { useState } from 'react'
import { Link, NavLink } from 'react-router-dom'
import { supabase } from './supabaseClient'
import shukLogo from './assets/Shuk-logo.png'
import ResumenStock from './ResumenStock'
import { PasswordProtectedAction, PasswordSettings } from './PasswordProtection'
import './Header.css'

function Header({ user }) {
  const [resumenAbierto, setResumenAbierto] = useState(false)
  const [passwordAbierta, setPasswordAbierta] = useState(false)

  async function cerrarSesion() {
    const { error } = await supabase.auth.signOut()
    if (error) alert('No se pudo cerrar la sesión: ' + error.message)
  }

  return (
    <header className="header">
      <nav className="nav">
        <Link to="/" className="brand" aria-label="Shuk, ir al inicio">
          <img src={shukLogo} alt="Shuk" className="brand-logo" />
        </Link>
        <div className="nav-links" aria-label="Navegación principal">
              <NavLink to="/" end className={({ isActive }) => `nav-link ${isActive ? 'nav-link-active' : ''}`}>Inicio</NavLink>
          <NavLink to="/clientes" className={({ isActive }) => `nav-link ${isActive ? 'nav-link-active' : ''}`}>Clientes</NavLink>
          <NavLink to="/ventas" className={({ isActive }) => `nav-link ${isActive ? 'nav-link-active' : ''}`}>Ventas</NavLink>
          <NavLink to="/ganancias" className={({ isActive }) => `nav-link ${isActive ? 'nav-link-active' : ''}`}>Ganancias</NavLink>
          <PasswordProtectedAction
            trigger={(abrir, cargando, error) => <button type="button" className="nav-link nav-resumen-stock" onClick={abrir} disabled={cargando} title={error || undefined}>Resumen Stock</button>}
            onAcceso={() => setResumenAbierto(true)}
            userId={user.id}
          />
        </div>
        <div className="nav-account">
          <span className="nav-user" title={user.email}>{user.email}</span>
          <span className="nav-avatar" aria-label="Cuenta actual">{user.email?.charAt(0).toUpperCase()}</span>
          <button type="button" className="nav-password" onClick={() => setPasswordAbierta(true)}>Contraseña</button>
          <button type="button" className="nav-logout" onClick={cerrarSesion}>Cerrar sesión</button>
        </div>
      </nav>
      <ResumenStock abierto={resumenAbierto} onCerrar={() => setResumenAbierto(false)} />
      <PasswordSettings abierto={passwordAbierta} onCerrar={() => setPasswordAbierta(false)} userId={user.id} />
    </header>
  )
}

export default Header
