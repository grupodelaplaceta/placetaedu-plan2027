// Cabeceras de servidor para Supabase. Las claves nuevas (sb_publishable_, sb_secret_) no son JWT: van solo en "apikey".
export const cabecerasSupabase = (key, extra = {}) => ({ apikey: key, ...(String(key).startsWith('sb_') ? {} : { Authorization: `Bearer ${key}` }), ...extra });
