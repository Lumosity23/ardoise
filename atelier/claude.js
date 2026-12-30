// La session de Claude sur le serveur : l'app la lance et la ferme, un autre conteneur la fait tourner (prof/).

const OUBLI = 30 * 60e3; // sans écran ouvert depuis ce temps, on la ferme

export function creerClaude({ URL_PROF, cle, Refus, dernierEcran, quandFermee }) {
  async function appel(route, post = true, corps = {}) {
    if (!URL_PROF) throw new Refus('Ici, Claude se lance depuis le terminal.');
    let r; try { r = await fetch(URL_PROF + route, { method: post ? 'POST' : 'GET', headers: { 'x-prof': cle }, body: post ? JSON.stringify(corps) : undefined, signal: AbortSignal.timeout(45000) }); } catch { throw new Refus('Le serveur de Claude ne répond pas.'); }
    if (!r.ok) throw new Refus(await r.text()); return r.json();
  }
  const choix = m => { if (m == null) return {}; if (!/^[a-z0-9][a-z0-9.\-[\]]{0,60}$/.test(m)) throw new Refus('Ce modèle n’est pas proposé.'); return { modele: m }; };
  const fermer = async () => { const e = await appel('/fermer'); quandFermee(); return e; };
  /** Un autre cours s'ouvre : sa session n'a pas à le suivre. */
  const quitter = async cours => { if (!URL_PROF) return; try { const e = await appel('/etat', false); if (e.marche && e.cours !== cours) { await appel('/fermer', true, { sauf: cours }); quandFermee(); } } catch { /* serveur de Claude absent */ } };
  if (URL_PROF) setInterval(async () => { try { const e = await appel('/etat', false); if (e.marche && Date.now() - Math.max(e.depuis, dernierEcran()) > OUBLI) await fermer(); } catch { /* au prochain tour */ } }, 10 * 60e3).unref();
  return {
    etat: async () => URL_PROF ? { branche: true, ...await appel('/etat', false) } : { branche: false },
    sessions: async () => URL_PROF ? { branche: true, ...await appel('/sessions', false) } : { branche: false, sessions: [] },
    modeles: async () => URL_PROF ? appel('/modeles', false) : [],
    consignes: async () => URL_PROF ? appel('/consignes', false) : [],
    async supprimer(cours) { const e = await appel('/etat', false); await appel('/supprimer', true, { cours }); if (e.cours === cours) quandFermee(); return {}; },
    /** `modele` ne sert que si la conversation commence : une session garde le sien. */
    lancer: async (cours, { modele } = {}) => appel('/lancer', true, { cours, ...choix(modele) }), fermer, quitter,
    matin: () => appel('/matin'),
    /** Une question écrite dans une note : la réponse se prépare à part, l'app vient la chercher. */
    async question({ id, texte, image, note, modele }) {
      if (!/^[\w-]{1,64}$/.test(id ?? '')) throw new Refus('Question illisible.'); if (image && !/^iVBOR[A-Za-z0-9+/=]{1,8000000}$/.test(image)) throw new Refus('Image illisible.');
      const t = String(texte ?? '').trim().slice(0, 4000); if (!t && !image) throw new Refus('La question est vide.');
      await appel('/question', true, { id, texte: t, image, note: String(note ?? '').slice(0, 300), ...choix(modele) }); return {};
    },
    reponse: ({ id }) => { if (!/^[\w-]{1,64}$/.test(id ?? '')) throw new Refus('Question illisible.'); return appel('/reponse', true, { id }); },
    async relancer(cours, { modele } = {}) { const m = choix(modele); if ((await appel('/etat', false)).marche) await fermer(); return appel('/lancer', true, { cours, neuf: true, ...m }); },
  };
}
