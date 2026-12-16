import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { useLocation } from 'react-router-dom'
import { supabase } from './supabaseClient'
import './PasswordProtection.css'

const PASSWORD_CHANGED_EVENT = 'shuk-password-changed'
const PASSWORD_SESSION_KEY = userId => `shuk-password-access-${userId}`

function bytesAHex(bytes) {
  return Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('')
}

async function generarHash(password, salt) {
  const datos = new TextEncoder().encode(`${salt}:${password}`)
  const hash = await crypto.subtle.digest('SHA-256', datos)
  return bytesAHex(new Uint8Array(hash))
}

function usePasswordConfig(userId) {
  const [estado, setEstado] = useState({ configuracion: undefined, error: '' })

  useEffect(() => {
    let vigente = true

    async function cargarConfiguracion() {
      const { data, error } = await supabase
        .from('password_protection')
        .select('password_hash, salt, enabled')
        .eq('user_id', userId)
        .maybeSingle()

      if (!vigente) return
      if (error) {
        setEstado({ configuracion: undefined, error: 'No se pudo cargar la configuración de contraseña.' })
      } else {
        setEstado({
          configuracion: data?.enabled ? data : null,
          error: ''
        })
      }
    }

    function actualizarConfiguracion(evento) {
      setEstado({ configuracion: evento.detail ?? null, error: '' })
    }

    cargarConfiguracion()
    window.addEventListener(PASSWORD_CHANGED_EVENT, actualizarConfiguracion)
    return () => {
      vigente = false
      window.removeEventListener(PASSWORD_CHANGED_EVENT, actualizarConfiguracion)
    }
  }, [userId])

  return estado
}

async function verificarPassword(password, configuracion) {
  if (!configuracion) return true
  const hash = await generarHash(password, configuracion.salt)
  return hash === configuracion.password_hash
}

async function guardarConfiguracion(password, userId) {
  const salt = bytesAHex(crypto.getRandomValues(new Uint8Array(16)))
  const password_hash = await generarHash(password, salt)
  const configuracion = { password_hash, salt, enabled: true }
  const { error } = await supabase
    .from('password_protection')
    .upsert({ user_id: userId, ...configuracion, updated_at: new Date().toISOString() }, { onConflict: 'user_id' })

  if (error) throw error
  return configuracion
}

function PasswordAccessModal({ abierto, onCerrar, onAcceso, configuracion }) {
  const [password, setPassword] = useState('')
  const [error, setError] = useState('')
  const [verificando, setVerificando] = useState(false)
  const inputRef = useRef(null)

  useEffect(() => {
    if (abierto) {
      setPassword('')
      setError('')
      setTimeout(() => inputRef.current?.focus(), 0)
    }
  }, [abierto])

  if (!abierto) return null

  async function enviar(evento) {
    evento.preventDefault()
    setVerificando(true)
    setError('')

    try {
      if (await verificarPassword(password, configuracion)) {
        onAcceso()
      } else {
        setError('Contraseña incorrecta.')
      }
    } catch {
      setError('No se pudo verificar la contraseña.')
    } finally {
      setVerificando(false)
    }
  }

  return createPortal(
    <div className="password-fondo" role="presentation" onMouseDown={onCerrar}>
      <section className="password-modal" role="dialog" aria-modal="true" aria-labelledby="password-acceso-titulo" onMouseDown={evento => evento.stopPropagation()}>
        <h2 id="password-acceso-titulo">Ingresar contraseña</h2>
        <p>Esta sección está protegida.</p>
        <form onSubmit={enviar}>
          <label htmlFor="password-acceso">Contraseña</label>
          <input ref={inputRef} id="password-acceso" type="password" autoComplete="current-password" value={password} onChange={evento => setPassword(evento.target.value)} required />
          {error && <p className="password-error" role="alert">{error}</p>}
          <div className="password-actions">
            <button type="button" className="btn btn-secondary" onClick={onCerrar}>Cancelar</button>
            <button type="submit" className="btn btn-primary" disabled={verificando}>{verificando ? 'Verificando…' : 'Ingresar'}</button>
          </div>
        </form>
      </section>
    </div>,
    document.body
  )
}

function PasswordSettingsModal({ abierto, onCerrar, userId }) {
  const { configuracion, error: errorCarga } = usePasswordConfig(userId)
  const [passwordActual, setPasswordActual] = useState('')
  const [passwordNueva, setPasswordNueva] = useState('')
  const [confirmacion, setConfirmacion] = useState('')
  const [error, setError] = useState('')
  const [guardando, setGuardando] = useState(false)

  if (!abierto) return null

  async function guardar(evento) {
    evento.preventDefault()
    if (configuracion && !(await verificarPassword(passwordActual, configuracion))) {
      return setError('La contraseña actual es incorrecta.')
    }
    if (passwordNueva.length < 6) return setError('La contraseña debe tener al menos 6 caracteres.')
    if (passwordNueva !== confirmacion) return setError('Las contraseñas no coinciden.')

    setGuardando(true)
    setError('')
    try {
      const nuevaConfiguracion = await guardarConfiguracion(passwordNueva, userId)
      window.dispatchEvent(new CustomEvent(PASSWORD_CHANGED_EVENT, { detail: nuevaConfiguracion }))
      onCerrar()
    } catch {
      setError('No se pudo guardar la contraseña.')
    } finally {
      setGuardando(false)
    }
  }

  async function desactivar() {
    if (!configuracion) return
    if (!(await verificarPassword(passwordActual, configuracion))) {
      return setError('La contraseña actual es incorrecta.')
    }

    setGuardando(true)
    setError('')
    try {
      const { error: errorEliminar } = await supabase
        .from('password_protection')
        .delete()
        .eq('user_id', userId)

      if (errorEliminar) throw errorEliminar
      window.dispatchEvent(new CustomEvent(PASSWORD_CHANGED_EVENT, { detail: null }))
      onCerrar()
    } catch {
      setError('No se pudo desactivar la contraseña.')
    } finally {
      setGuardando(false)
    }
  }

  const cargando = configuracion === undefined

  return createPortal(
    <div className="password-fondo" role="presentation" onMouseDown={onCerrar}>
      <section className="password-modal" role="dialog" aria-modal="true" aria-labelledby="password-config-titulo" onMouseDown={evento => evento.stopPropagation()}>
        <h2 id="password-config-titulo">Contraseña</h2>
        <p>{configuracion ? 'La protección está activada.' : 'Activá una contraseña para proteger las pestañas.'}</p>
        <form onSubmit={guardar}>
          {configuracion && <>
            <label htmlFor="password-actual">Contraseña actual</label>
            <input id="password-actual" type="password" autoComplete="current-password" value={passwordActual} onChange={evento => setPasswordActual(evento.target.value)} required />
          </>}
          <label htmlFor="password-nueva">{configuracion ? 'Nueva contraseña' : 'Crear contraseña'}</label>
          <input id="password-nueva" type="password" autoComplete="new-password" value={passwordNueva} onChange={evento => setPasswordNueva(evento.target.value)} required />
          <label htmlFor="password-confirmar">Repetir contraseña</label>
          <input id="password-confirmar" type="password" autoComplete="new-password" value={confirmacion} onChange={evento => setConfirmacion(evento.target.value)} required />
          {(error || errorCarga) && <p className="password-error" role="alert">{error || errorCarga}</p>}
          <div className="password-actions">
            {configuracion && <button type="button" className="btn btn-danger" onClick={desactivar} disabled={guardando}>Desactivar</button>}
            <button type="button" className="btn btn-secondary" onClick={onCerrar}>Cerrar</button>
            <button type="submit" className="btn btn-primary" disabled={guardando || cargando || errorCarga}>{guardando ? 'Guardando…' : configuracion ? 'Actualizar' : 'Activar'}</button>
          </div>
        </form>
      </section>
    </div>,
    document.body
  )
}

function PasswordGateState({ children, userId, requerirCadaEntrada }) {
  const [accesoConcedido, setAccesoConcedido] = useState(
    () => !requerirCadaEntrada && sessionStorage.getItem(PASSWORD_SESSION_KEY(userId)) === 'true'
  )
  const [popupAbierto, setPopupAbierto] = useState(true)
  const { configuracion, error } = usePasswordConfig(userId)

  function concederAcceso() {
    sessionStorage.setItem(PASSWORD_SESSION_KEY(userId), 'true')
    setAccesoConcedido(true)
  }

  useEffect(() => {
    function mantenerAccesoActual() {
      sessionStorage.setItem(PASSWORD_SESSION_KEY(userId), 'true')
      setAccesoConcedido(true)
    }

    window.addEventListener(PASSWORD_CHANGED_EVENT, mantenerAccesoActual)
    return () => window.removeEventListener(PASSWORD_CHANGED_EVENT, mantenerAccesoActual)
  }, [userId])

  if (error) {
    return <main className="password-bloqueado"><h2>No se pudo cargar la protección</h2><p role="alert">{error}</p></main>
  }
  if (configuracion === undefined) return null
  if (!configuracion || accesoConcedido) return children

  return (
    <>
      <PasswordAccessModal
        abierto={popupAbierto}
        onCerrar={() => setPopupAbierto(false)}
        onAcceso={concederAcceso}
        configuracion={configuracion}
      />
      {!popupAbierto && (
        <main className="password-bloqueado">
          <h2>Acceso bloqueado</h2>
          <p>Ingresá la contraseña para abrir esta pestaña.</p>
          <button type="button" className="btn btn-primary" onClick={() => setPopupAbierto(true)}>Ingresar contraseña</button>
        </main>
      )}
    </>
  )
}

export function PasswordGate({ children, userId }) {
  const ubicacion = useLocation()
  const requerirCadaEntrada = ubicacion.pathname === '/ganancias'
  return (
    <PasswordGateState key={ubicacion.pathname} userId={userId} requerirCadaEntrada={requerirCadaEntrada}>
      {children}
    </PasswordGateState>
  )
}

export function PasswordProtectedAction({ trigger, onAcceso, userId }) {
  const [popupAbierto, setPopupAbierto] = useState(false)
  const { configuracion, error } = usePasswordConfig(userId)

  function abrir() {
    if (configuracion) setPopupAbierto(true)
    else if (configuracion === null) onAcceso()
  }

  return (
    <>
      {trigger(abrir, configuracion === undefined, error)}
      <PasswordAccessModal
        abierto={popupAbierto}
        onCerrar={() => setPopupAbierto(false)}
        onAcceso={() => {
          setPopupAbierto(false)
          onAcceso()
        }}
        configuracion={configuracion}
      />
    </>
  )
}

export function PasswordSettings({ abierto, onCerrar, userId }) {
  if (!abierto) return null
  return <PasswordSettingsModal abierto onCerrar={onCerrar} userId={userId} />
}
