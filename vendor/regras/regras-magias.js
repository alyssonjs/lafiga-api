// GERADO por front-lafiga/scripts/regras/empacota-regras-magias.mjs — não editar à mão (doc 56).
// fonte-sha256: 72085a740bfccdb001add1b0607c2076154fbf57d61ea60bb0bf3d7dd9b30d1c
// commit: 121d594c
// arquivos: src/jogo/regras/magias/esquema.ts, src/jogo/combate/dadosDaSemente.ts, src/jogo/regras/magias/dados.ts, src/jogo/regras/magias/eventos.ts, src/jogo/regras/magias/executor.ts, src/jogo/regras/magias/defs/bless.json, src/jogo/regras/magias/defs/fireball.json, src/jogo/regras/magias/defs/hex.json, src/jogo/regras/magias/defs/shield.json, src/jogo/regras/magias/defs/moonbeam.json, src/jogo/regras/magias/defs/bane.json, src/jogo/regras/magias/defs/shield-of-faith.json, src/jogo/regras/magias/defs/mage-armor.json, src/jogo/regras/magias/defs/barkskin.json, src/jogo/regras/magias/defs/blur.json, src/jogo/regras/magias/defs/resistance.json, src/jogo/regras/magias/defs/blade-ward.json, src/jogo/regras/magias/defs/stoneskin.json, src/jogo/regras/magias/defs/magic-missile.json, src/jogo/regras/magias/defs/inflict-wounds.json, src/jogo/regras/magias/defs/shatter.json, src/jogo/regras/magias/defs/arms-of-hadar.json, src/jogo/regras/magias/defs/cure-wounds.json, src/jogo/regras/magias/defs/healing-word.json, src/jogo/regras/magias/defs/prayer-of-healing.json, src/jogo/regras/magias/defs/mass-healing-word.json, src/jogo/regras/magias/defs/mass-cure-wounds.json, src/jogo/regras/magias/definicoes.ts, src/jogo/regras/magias/index.ts
/* eslint-disable */
var RegrasMagias = (function () {
"use strict";
var __m = {};
__m["src/jogo/regras/magias/esquema.ts"] = (function () {
/**
 * O ESQUEMA DAS REGRAS DE MAGIA (doc 56, Fase 1; o RELATÓRIO BG3 × Lafiga §5.2). Uma magia é DADO: custo, mira, rolagem e
 * uma lista de EFEITOS por gatilho (`quando`: sempre / falha / sucesso / acerto / erro). O que dura é um STATUS, que
 * carrega BOOSTS (o que muda enquanto ele existe), PASSIVAS com gatilho, AÇÕES CONCEDIDAS e quando sai (`remove_quando`).
 * A zona que fica (Raio Lunar) é uma ZONA com AURA, que usa a mesma rolagem + efeitos por gatilho.
 *
 * Tudo é JSON puro e o registro é ABERTO: os `faz` (efeitos), os boosts e os testes de condição são chaves de mapa,
 * não uniões fechadas. Uma magia nova entra com um JSON; um efeito novo, com uma linha no registro do executor.
 *
 * O "subir de nível" é uma TABELA (`porNivel`), como no BG3: cada espaço sobrescreve os `params` da magia, e os efeitos
 * leem `$param`. Puro: sem React, sem Pixi, sem DOM; só imports relativos (o empacotador do servidor depende disso).
 */

                                                                     
const ATRIBUTOS                      = ['for', 'des', 'con', 'int', 'sab', 'car'];

/** Do ponto de vista do ALVO: `falha`/`sucesso` = o TR do alvo; `acerto`/`erro` = o ataque contra ele. */
                                                                        
const QUANDOS                    = ['sempre', 'falha', 'sucesso', 'acerto', 'erro'];

/** Número ou texto; o texto que começa com `$` é um parâmetro (`$dano`, `$escolha`, `$atributo`). */
                                    
                                                     

                                                                                                  
/** `turnos` = rodadas (1 min = 10); `ate` = um marco (`inicio_da_vez_do_conjurador`). */
                                                                 
/** `tipo`: `alvos` (escolhidos, até `n`), `si`, `area` (quem está no raio do `ponto`), `ponto` (a zona). */
                                                                                                                             
                                                                             
                                                                                                                   
/** `alvo`: `alvo` (cada alvo; o padrão), `conjurador` (uma vez) ou `ponto` (uma vez, no ponto). */
                                                                                                         
                                                                                
                                                                                      

                                         
                                                           
                                                                                         
                                               
                             
                  
                                                                                                         
                                              
                                                                                        
                            
   

                                                                        
                                                                                               
                                                                                                                             
                                          
                                         
                                                                                               
                                                                                                                                 
                                    
   
                                                                                                                                         
                                        
                                                                             
                                                      
   
/** Um arquivo `defs/*.json`: a magia e as peças dela (os status e as zonas que ela cria). */
                                                                                                                                             

// ── A ENTRADA (o retrato da cena que o executor recebe) ──────────────────────────────────────────────────────────

                                                       
                                                                                                                                                   
/**
 * O retrato de uma criatura. `ca` é a CA SEM os status do núcleo (o executor soma os boosts de `ca` dos `status`).
 * `trs` (o bônus total do TR) vence `mods` + `prof`; `posicao` em METROS (o adaptador converte a célula de 1,5 m).
 */
                              
                                           
                                                         
                                                                    
                                                                                           
                                                                      
                                                                                                         
                                                          
                                  
                                                    
                  
   
/** A zona posta (o `zona_criada` guardado pelo chamador): o que o disparo e o mover precisam. */
                                                                                                                      
                                                  
                                                                                                                    
                                                                               
                                
                       
                                                                                                                  
                                                                    
                                                                                                        
                                              
                                                                                                                   
                          
                                                                             
                
                                                                                                            
                                     
                                                                        
                                      
                  
                                                                                                               
                         
   

// ── A VALIDAÇÃO ─────────────────────────────────────────────────────────────────────────────────────────────────

/** O que a validação precisa saber do registro (só os nomes: o registro é aberto). */
                                        
                                                                                            
                                                                                                                           
   
/** Os parâmetros que o executor sempre põe (além dos `params` da magia). */
const PARAMS_DO_EXECUTOR = new Set(['escolha', 'circulo']);
const ehObjeto = (v         )                               => !!v && typeof v === 'object' && !Array.isArray(v);
const refs = (v         , acc           = [])           => {
  if (typeof v === 'string' && v.startsWith('$')) acc.push(v.slice(1));
  else if (Array.isArray(v)) v.forEach(x => refs(x, acc));
  else if (ehObjeto(v)) Object.values(v).forEach(x => refs(x, acc));
  return acc;
};

function validaCondicao(c         , onde        , nomes                 , erros          )       {
  if (!ehObjeto(c) || typeof c.teste !== 'string') { erros.push(`${onde}: condição sem "teste"`); return; }
  if (!nomes.condicoes.has(c.teste)) erros.push(`${onde}: teste de condição desconhecido "${c.teste}"`);
}
function validaEfeitos(efeitos         , onde        , rolagem                     , nomes                 ,
  statusLocais                     , zonasLocais                     , erros          )       {
  if (!Array.isArray(efeitos) || !efeitos.length) { erros.push(`${onde}: "efeitos" vazio`); return; }
  efeitos.forEach((e         , i        ) => {
    const aqui = `${onde}.efeitos[${i}]`;
    if (!ehObjeto(e) || typeof e.faz !== 'string') { erros.push(`${aqui}: efeito sem "faz"`); return; }
    if (!nomes.efeitos.has(e.faz)) erros.push(`${aqui}: efeito desconhecido "${e.faz}"`);
    const quando = (e.quando ?? 'sempre')          ;
    if (!QUANDOS.includes(quando          )) erros.push(`${aqui}: "quando" inválido "${quando}"`);
    if ((quando === 'falha' || quando === 'sucesso') && rolagem?.tipo !== 'tr') erros.push(`${aqui}: "${quando}" pede rolagem de TR`);
    if ((quando === 'acerto' || quando === 'erro') && rolagem?.tipo !== 'ataque') erros.push(`${aqui}: "${quando}" pede rolagem de ataque`);
    if (e.alvo !== undefined && !['alvo', 'conjurador', 'ponto'].includes(e.alvo          )) erros.push(`${aqui}: "alvo" inválido`);
    if (e.faz === 'status' || e.faz === 'mover_status') {
      const id = (e.id ?? e.status)          ;
      if (typeof id !== 'string' || !(statusLocais.has(id) || nomes.status.has(id))) erros.push(`${aqui}: status desconhecido "${String(id)}"`);
    }
    if (e.faz === 'zona' || e.faz === 'mover_zona') {
      const id = (e.id ?? e.zona)          ;
      if (typeof id !== 'string' || !(zonasLocais.has(id) || nomes.zonas.has(id))) erros.push(`${aqui}: zona desconhecida "${String(id)}"`);
    }
    if (e.faz === 'dano' && (typeof e.dados !== 'string' || typeof e.tipo !== 'string')) erros.push(`${aqui}: dano sem "dados"/"tipo"`);
  });
}

/** Confere um pacote contra o esquema e o registro. Devolve a lista de erros (vazia = válido). */
function validaPacote(p         , nomes                 )           {
  const erros           = [];
  if (!ehObjeto(p) || !ehObjeto(p.magia)) return ['o pacote precisa de "magia"'];
  const m = p.magia                           ;
  const onde = `magia ${String(m.id)}`;
  const status = Array.isArray(p.status) ? p.status                              : [];
  const zonas = Array.isArray(p.zonas) ? p.zonas                              : [];
  const statusLocais = new Set(status.map(s => String(s.id))), zonasLocais = new Set(zonas.map(z => String(z.id)));
  if (typeof m.id !== 'string' || !/^[a-z0-9-]+$/.test(m.id)) erros.push(`${onde}: "id" precisa ser o apiIndex (a-z, 0-9, -)`);
  if (typeof m.nome !== 'string' || !m.nome) erros.push(`${onde}: "nome" vazio`);
  if (typeof m.nivel !== 'number' || !Number.isInteger(m.nivel) || m.nivel < 0 || m.nivel > 9) erros.push(`${onde}: "nivel" de 0 a 9`);
  const custo = m.custo                                       ;
  if (!ehObjeto(custo) || !(custo.acao || custo.bonus || custo.reacao)) erros.push(`${onde}: "custo" sem ação, bônus ou reação`);
  else if (typeof m.nivel === 'number' && m.nivel > 0 && custo.espaco !== m.nivel) erros.push(`${onde}: "custo.espaco" deve ser o nível (${m.nivel})`);
  const mira = m.mira                                       ;
  if (!ehObjeto(mira) || typeof mira.tipo !== 'string' || !nomes.tiposDeMira.has(mira.tipo)) erros.push(`${onde}: "mira.tipo" inválido`);
  const rolagem = m.rolagem                       ;
  if (rolagem !== undefined) {
    if (!ehObjeto(rolagem) || !['tr', 'ataque'].includes(String(rolagem.tipo))) erros.push(`${onde}: "rolagem.tipo" é tr ou ataque`);
    else if (rolagem.tipo === 'tr' && !ATRIBUTOS.includes(rolagem.atributo            )) erros.push(`${onde}: TR sem atributo válido`);
    if (ehObjeto(rolagem) && rolagem.desvantagem_se !== undefined) validaCondicao(rolagem.desvantagem_se, `${onde}.rolagem`, nomes, erros);
  }
  if (m.escolha !== undefined) {
    const e = m.escolha                           ;
    if (!ehObjeto(e) || typeof e.pergunta !== 'string' || !Array.isArray(e.opcoes) || !e.opcoes.length) erros.push(`${onde}: "escolha" precisa de pergunta e opções`);
  }
  validaEfeitos(m.efeitos, onde, rolagem, nomes, statusLocais, zonasLocais, erros);
  // Os parâmetros: todo `$x` usado existe; a tabela só tem espaços do nível para cima e só sobrescreve o que existe.
  const params = ehObjeto(m.params) ? m.params : {};
  const conhecidos = new Set([...Object.keys(params), ...PARAMS_DO_EXECUTOR]);
  for (const r of refs([m.efeitos, m.mira, m.duracao])) if (!conhecidos.has(r)) erros.push(`${onde}: parâmetro "$${r}" sem valor em "params"`);
  if (m.porNivel !== undefined) {
    if (!ehObjeto(m.porNivel)) erros.push(`${onde}: "porNivel" precisa ser uma tabela`);
    else for (const [nivel, valores] of Object.entries(m.porNivel)) {
      const n = Number(nivel);
      if (!Number.isInteger(n) || n < (m.nivel          ) || n > 9) erros.push(`${onde}: porNivel "${nivel}" fora de ${String(m.nivel)}–9`);
      if (!ehObjeto(valores)) { erros.push(`${onde}: porNivel "${nivel}" precisa ser um objeto`); continue; }
      for (const k of Object.keys(valores)) if (!(k in params)) erros.push(`${onde}: porNivel "${nivel}" muda "${k}", que não está em "params"`);
    }
  }
  status.forEach((s, i) => {
    const aqui = `status ${String(s.id ?? i)}`;
    if (typeof s.id !== 'string' || typeof s.nome !== 'string') erros.push(`${aqui}: precisa de "id" e "nome"`);
    for (const b of Array.isArray(s.boosts) ? s.boosts                              : []) {
      if (!ehObjeto(b) || typeof b.faz !== 'string' || !nomes.boosts.has(b.faz)) erros.push(`${aqui}: boost desconhecido "${String(b?.faz)}"`);
    }
    for (const [j, pa] of (Array.isArray(s.passivas) ? s.passivas                              : []).entries()) {
      if (!nomes.gatilhos.has(String(pa.gatilho))) erros.push(`${aqui}: gatilho desconhecido "${String(pa.gatilho)}"`);
      if (pa.se !== undefined) validaCondicao(pa.se, `${aqui}.passivas[${j}]`, nomes, erros);
      validaEfeitos(pa.efeitos, `${aqui}.passivas[${j}]`, undefined, nomes, statusLocais, zonasLocais, erros);
    }
    for (const [j, c] of (Array.isArray(s.concede) ? s.concede                              : []).entries()) {
      if (typeof c.id !== 'string' || !ehObjeto(c.custo)) erros.push(`${aqui}.concede[${j}]: precisa de "id" e "custo"`);
      if (c.se !== undefined) validaCondicao(c.se, `${aqui}.concede[${j}]`, nomes, erros);
      validaEfeitos(c.efeitos, `${aqui}.concede[${j}]`, undefined, nomes, statusLocais, zonasLocais, erros);
    }
  });
  zonas.forEach((z, i) => {
    const aqui = `zona ${String(z.id ?? i)}`;
    if (typeof z.id !== 'string' || typeof z.raio_m !== 'number') erros.push(`${aqui}: precisa de "id" e "raio_m"`);
    const aura = z.aura                                       ;
    if (!ehObjeto(aura) || !Array.isArray(aura.gatilhos) || !aura.gatilhos.length) { erros.push(`${aqui}: "aura.gatilhos" vazio`); return; }
    for (const g of aura.gatilhos) if (!nomes.gatilhos.has(String(g))) erros.push(`${aqui}: gatilho desconhecido "${String(g)}"`);
    const r = aura.rolagem                       ;
    if (r?.desvantagem_se !== undefined) validaCondicao(r.desvantagem_se, `${aqui}.aura.rolagem`, nomes, erros);
    validaEfeitos(aura.efeitos, `${aqui}.aura`, r, nomes, statusLocais, zonasLocais, erros);
  });
  return erros;
}
return { ATRIBUTOS, QUANDOS, validaPacote };
})();
__m["src/jogo/combate/dadosDaSemente.ts"] = (function () {
/**
 * OS DADOS PELA SEMENTE (doc 28, MW5): o encontro do servidor tem uma semente; o dado n dele é sempre o mesmo. O anfitrião
 * rola por aqui e manda quantos já saíram (`dados`) em cada passo; qualquer tela (e quem assume o anfitrião) refaz o mesmo
 * d20 pela semente e pelo número. Puro: sem `Math.random`.
 */

/** um número em [0, 1) do par (semente, n): mistura de 32 bits (mulberry32 sobre semente ⊕ n·φ) */
function fracaoDaSemente(semente        , n        )         {
  let t = ((semente >>> 0) ^ Math.imul(n + 1, 0x9e3779b9)) >>> 0;
  t = (t + 0x6d2b79f5) >>> 0;
  t = Math.imul(t ^ (t >>> 15), t | 1);
  t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}

/** o dado n (de 0) com `lados` faces: 1..lados */
const dadoDaSemente = (semente        , n        , lados        )         =>
  1 + Math.floor(fracaoDaSemente(semente, n) * Math.max(1, Math.floor(lados)));

/** o rolador do motor (`rolar(lados)`) pela semente, a partir do dado `inicio`; `usados()` = o próximo n */
function roladorDaSemente(semente        , inicio = 0)                                                             {
  let n = inicio;
  return { rolar: (lados) => dadoDaSemente(semente, n++, lados), usados: () => n };
}
return { fracaoDaSemente, dadoDaSemente, roladorDaSemente };
})();
__m["src/jogo/regras/magias/dados.ts"] = (function () {
/**
 * Os DADOS do núcleo (doc 56): o executor só rola pelo `rolar(lados)` que recebe. Quem dá o `rolar` é o servidor — a
 * semente do encontro + o contador (`dadosDaSemente.ts`, doc 28 MW5) ou a semente nova da mesa — ou o teste, com uma fila
 * fixa. Assim o resultado é determinístico dado os dados, e qualquer tela refaz a conta pela semente e pelo número.
 */
const { roladorDaSemente } = __m["src/jogo/combate/dadosDaSemente.ts"];
                                                

                                                
/** `sinal: -1` = os dados SUBTRAEM (o −1d4 da Perdição). */
                                                                                          
                                                                                                             

/** `8d6`, `1d4`, `2d10+3`, `1d6-1`, `-1d4`, `5` (só o número). Recusa o resto (o JSON da magia é conferido na validação). */
function analisaExpressao(texto        )            {
  const t = String(texto).replace(/\s+/g, '').toLowerCase();
  const m = /^([+-]?)(\d*)d(\d+)([+-]\d+)?$/.exec(t);
  if (m) return { n: m[2] === '' ? 1 : Number(m[2]), lados: Number(m[3]), bonus: m[4] ? Number(m[4]) : 0, ...(m[1] === '-' ? { sinal: -1          } : {}) };
  if (/^[+-]?\d+$/.test(t)) return { n: 0, lados: 0, bonus: Number(t) };
  throw new Error(`expressão de dado inválida: "${texto}"`);
}
const textoDaExpressao = (e           )         =>
  `${e.n ? `${e.sinal === -1 ? '-' : ''}${e.n}d${e.lados}` : ''}${e.bonus ? `${e.bonus > 0 && e.n ? '+' : ''}${e.bonus}` : e.n ? '' : '0'}`;

/** Rola a expressão; `dobra` (o crítico) dobra a quantidade de dados, não o bônus (PHB). */
function rolaExpressao(texto        , rolar         , dobra = false)         {
  const e = analisaExpressao(texto), n = e.n * (dobra ? 2 : 1);
  const dados           = [];
  for (let i = 0; i < n; i++) dados.push(rolar(e.lados));
  const expressao = textoDaExpressao({ ...e, n });
  return { expressao, dados, bonus: e.bonus, total: (e.sinal ?? 1) * dados.reduce((s, d) => s + d, 0) + e.bonus };
}

/** O d20 com vantagem/desvantagem (as duas faces ficam no evento). */
function rolaD20(rolar         , modo                                        = 'normal')                                                          {
  const a = rolar(20);
  if (modo === 'normal') return { natural: a, faces: [a] };
  const b = rolar(20);
  return { natural: modo === 'vantagem' ? Math.max(a, b) : Math.min(a, b), faces: [a, b] };
}

/** O rolador da entrada: a semente + o contador (o mesmo `dadoDaSemente` do jogo) ou a fila fixa; `usados` = quantos saíram. */
function roladorDaEntrada(dados                )                                                                     {
  if ('fila' in dados) {
    let i = 0;
    const fila = dados.fila;
    return { inicio: 0, usados: () => i, rolar: (lados) => {
      if (i >= fila.length) throw new Error(`a fila de dados acabou (pediu o ${i + 1}º, um d${lados})`);
      const v = Math.floor(Number(fila[i++]));
      if (!(v >= 1 && v <= lados)) throw new Error(`o dado ${i}º da fila (${v}) não cabe num d${lados}`);
      return v;
    } };
  }
  const inicio = Math.max(0, Math.floor(dados.inicio ?? 0));
  const r = roladorDaSemente(Math.floor(dados.semente) >>> 0, inicio);
  return { inicio, rolar: r.rolar, usados: () => r.usados() - inicio };
}
return { analisaExpressao, textoDaExpressao, rolaExpressao, rolaD20, roladorDaEntrada };
})();
__m["src/jogo/regras/magias/eventos.ts"] = (function () {
/**
 * Os EVENTOS do núcleo (doc 56): a saída do executor é uma lista ORDENADA de objetos JSON puros. O jogo, a mesa e a
 * camada do VFX leem a mesma lista: o jogo e a mesa aplicam (PV, status, zonas), o VFX anima (o raio, o número que sobe,
 * o anel no chão). `aplicaEventos` é a forma canônica de aplicar no retrato (o `estadoNovo` sai dela).
 */
                                                                                   

                                                                                                                               
                                                                             
/** Cada dado que saiu: o TR (com o d20, o bônus e os dados de boost), o ataque, o dano, a concentração. */
                                                                                                                                 
                                                              
                                                                                          
                                                                                                                              
                                                                                                        
                                                                                           
                                                                                                                  
                                                                                             
                                                                                                 
/** A cura (Curar Ferimentos): o rolado + o mod. de conjuração, até o PV máximo. `semEfeito` = o alvo não pode ser curado
 *  pela magia (o morto-vivo e o constructo, pela tag). */
                                                                                                                          
                                                                            
                                                                                                                  
                                                                                                
                                                                        
                                                                                                                                           
                                                                                                                                                  
                                                                                                                            
                                                                                                                   
                                                                                                        
                                                                                                                           
                                                                                                                                                   
                                                                                                                                         
                                                                                                                                 
                                    
                                                                                                                             
                                                                                                                                     
/** O Escudo: o ataque que acertou é conferido de novo contra a CA nova. */
                                                                                                                           
                                                                                                                    
                                                                        

                                                                                                                             
                                                                                                     
                                                                                             

/** Aplica UM evento no mapa de fichas (por id). Os eventos que não mudam a ficha (rolagem, zona, VFX) passam direto. */
function aplicaEvento(fichas                    , e        )       {
  const muda = (id        , f                     ) => { const x = fichas.get(id); if (x) fichas.set(id, f(x)); };
  switch (e.tipo) {
    case 'dano':
      muda(e.alvo, x => ({ ...x, pv: e.pvDepois, pvTemp: e.pvTempDepois }));
      break;
    case 'cura':
      muda(e.alvo, x => ({ ...x, pv: e.pvDepois }));
      break;
    case 'status_aplicado':
      muda(e.alvo, x => {
        const novo              = { id: e.status, conjurador: e.conjurador, ...(e.magia ? { magia: e.magia } : {}),
          ...(e.params ? { params: e.params } : {}), concentracao: e.concentracao, ...(e.duracao ? { duracao: e.duracao } : {}) };
        return { ...x, status: [...(x.status ?? []).filter(s => s.id !== e.status || s.conjurador !== e.conjurador), novo] };
      });
      break;
    case 'status_removido':
      muda(e.alvo, x => ({ ...x, status: (x.status ?? []).filter(s => s.id !== e.status || s.conjurador !== e.conjurador) }));
      break;
    case 'concentracao':
      muda(e.conjurador, x => ({ ...x, concentracao: e.estado === 'inicio' ? { magia: e.magia } : null }));
      break;
    default:
      break;
  }
}

/** Aplica a lista inteira num retrato (sem mudar o de entrada): a forma canônica do `estadoNovo`. */
function aplicaEventos(fichas                  , eventos                   )          {
  const mapa = new Map(fichas.map(f => [f.id, f]         ));
  for (const e of eventos) aplicaEvento(mapa, e);
  return [...mapa.values()];
}
return { aplicaEvento, aplicaEventos };
})();
__m["src/jogo/regras/magias/executor.ts"] = (function () {
/**
 * O EXECUTOR do núcleo (doc 56): recebe a entrada (o retrato da cena + a magia, o espaço, a escolha, o ponto), o
 * `rolar` e o registro, e devolve a lista ordenada de eventos e o retrato novo. Não guarda estado e não sabe de tela:
 * o servidor (pelo mini_racer), o jogo e a mesa chamam a MESMA função.
 *
 * Os 4 modos: `conjurar` (a magia), `acao_concedida` (mover a Bruxaria, mover o Raio Lunar), `zona` (o disparo da aura:
 * entrar, começar a vez) e `gatilho` (as passivas: o +1d6 da Bruxaria ao acertar).
 *
 * O REGISTRO é aberto: `efeitos` (o `faz` de cada efeito), `condicoes` (o `teste` das condições), `boosts`, `gatilhos`
 * e as definições (magias, status, zonas). Um efeito novo é uma entrada no mapa, não um `if` no executor.
 */
const { validaPacote } = __m["src/jogo/regras/magias/esquema.ts"];
const { rolaD20, rolaExpressao } = __m["src/jogo/regras/magias/dados.ts"];
const { aplicaEvento } = __m["src/jogo/regras/magias/eventos.ts"];

                        
                                                                                                 
                                                                         
                                           
                                                                                  
                                                                
                                                                                            
                                                                                            
                  
                                                                           
                  
  
                                                                                            
                                                                                                                              
                        
                                                                                                                     
                                                                                  
                                                                       
  
                                                                           

// ── O que dá erro de jogo (a recusa) sobe como objeto, não como exceção de código ──────────────────────────────────
                                 
const recusa = (motivo        )        => { throw { recusa: motivo }          ; };
const ehRecusa = (e         )              => !!e && typeof e === 'object' && typeof (e          ).recusa === 'string';

// ── Parâmetros ──────────────────────────────────────────────────────────────────────────────────────────────────
/** Troca `$x` pelo valor de `params` (em profundidade: objetos e listas). Parâmetro sem valor é erro da definição. */
function resolve(v         , params        )          {
  if (typeof v === 'string' && v.startsWith('$')) {
    const nome = v.slice(1);
    if (!(nome in params)) throw new Error(`parâmetro "$${nome}" sem valor`);
    return params[nome];
  }
  if (Array.isArray(v)) return v.map(x => resolve(x, params));
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, resolve(x, params)]));
  return v;
}
const numero = (v         , params        )         => {
  const n = Number(resolve(v, params));
  if (!Number.isFinite(n)) throw new Error(`"${String(v)}" não é número`);
  return n;
};
/** Os params da magia no espaço: a base + a linha da tabela `porNivel` do maior espaço ≤ o usado (a tabela pode pular). */
function paramsDoNivel(m                  , circulo        )         {
  const linhas = Object.keys(m.porNivel ?? {}).map(Number).filter(n => n <= circulo).sort((a, b) => a - b);
  const linha = linhas.length ? m.porNivel?.[String(linhas[linhas.length - 1])] ?? {} : {};
  return { ...(m.params ?? {}), ...linha };
}

// ── A ficha ─────────────────────────────────────────────────────────────────────────────────────────────────────
const ficha = (ctx          , id        )        => ctx.fichas.get(id) ?? recusa(`criatura fora do retrato: ${id}`);
const mod = (f       , a          )         => f.mods?.[a] ?? 0;
const bonusDeTr = (f       , a          )         =>
  f.trs?.[a] ?? mod(f, a) + (f.proficienteEmTr?.includes(a) ? f.prof ?? 0 : 0);
                                                                                                                
/** Os boosts de todos os status da ficha, com os `$params` do status já trocados. */
function boostsDe(reg          , f       )               {
  return (f.status ?? []).flatMap(s => (reg.status.get(s.id)?.boosts ?? [])
    .map(b => ({ ...(resolve(b, s.params ?? {})                           ), faz: b.faz, fonte: s.id, conjurador: s.conjurador })));
}
/**
 * A CA com os status: a BASE (`ca_base`: a Armadura Arcana, 13 + DES, vale se for maior que a de agora), mais os `ca`
 * (o Escudo, o Escudo da Fé), e o PISO (`ca_minima`: a Pele de Árvore, 16).
 */
const caEfetiva = (reg          , f       )         => {
  const bs = boostsDe(reg, f);
  const base = bs.filter(b => b.faz === 'ca_base')
    .reduce((m, b) => Math.max(m, Number(b.valor ?? 0) + (b.mais ? mod(f, b.mais            ) : 0)), f.ca);
  const total = base + bs.filter(b => b.faz === 'ca').reduce((s, b) => s + Number(b.valor ?? 0), 0);
  return bs.filter(b => b.faz === 'ca_minima').reduce((m, b) => Math.max(m, Number(b.valor ?? 0)), total);
};
const distancia = (a       , b       )         => Math.hypot(a.x - b.x, a.y - b.y);

/** O tipo de dano canônico (sem acento, em PT), o mesmo para o jogo, a mesa (Ruby) e o Open5e. */
const SINONIMOS                                   = {
  fire: 'fogo', cold: 'frio', lightning: 'eletrico', relampago: 'eletrico', acid: 'acido', thunder: 'trovao', poison: 'veneno',
  necrotic: 'necrotico', radiant: 'radiante', psychic: 'psiquico', force: 'energia', forca: 'energia', bludgeoning: 'concussao',
  contundente: 'concussao', piercing: 'perfurante', slashing: 'cortante',
};
/** Sem o `normalize('NFD')`: o V8 do mini_racer pode vir sem ICU, e aí o normalize não tira o acento. */
const SEM_ACENTO                                   = { á: 'a', à: 'a', â: 'a', ã: 'a', é: 'e', ê: 'e', í: 'i', ó: 'o', ô: 'o', õ: 'o', ú: 'u', ü: 'u', ç: 'c' };
const tipoCanonico = (t        )         => {
  const s = String(t).trim().toLowerCase().replace(/[áàâãéêíóôõúüç]/g, c => SEM_ACENTO[c] ?? c);
  return SINONIMOS[s] ?? s;
};
/** PHB p. 197, na precedência do `mitigateDamage` do Lafiga: imune > vulnerável > resistente. A metade vem ANTES. */
function mitiga(reg          , f       , quantia        , tipo        )                                                    {
  const tem = (lista                               ) => (lista ?? []).some(x => tipoCanonico(x) === tipo);
  // O dano do núcleo é sempre de MAGIA: a resistência só contra arma (`so_arma`, a Proteção contra Lâminas) ou só contra o
  // não mágico (`nao_magico`, a Pele de Pedra) não vale aqui (a mesa e o motor a leem nos ataques com arma).
  const resistenciasDosStatus = boostsDe(reg, f).filter(b => b.faz === 'resistencia' && !b.so_arma && !b.nao_magico).map(b => String(b.tipo));
  if (tem(f.imunidades)) return { final: 0, mitigacao: 'imune' };
  if (tem(f.vulnerabilidades)) return { final: quantia * 2, mitigacao: 'vulneravel' };
  if (tem(f.resistencias) || tem(resistenciasDosStatus)) return { final: Math.floor(quantia / 2), mitigacao: 'resistente' };
  return { final: quantia, mitigacao: 'normal' };
}

// ── Os eventos ──────────────────────────────────────────────────────────────────────────────────────────────────
const emite = (ctx          , e        )       => { ctx.eventos.push(e); aplicaEvento(ctx.fichas, e); };
/** O boost de uso único (`uma_vez`: a Resistência) usado numa rolagem: o status que o carrega sai. */
function consomeUmaVez(ctx          , quem        , usados                       )       {
  const vistos = new Set        ();
  for (const b of usados) {
    const chave = `${b.fonte}|${b.conjurador}`;
    if (!b.uma_vez || vistos.has(chave)) continue;
    vistos.add(chave);
    emite(ctx, { tipo: 'status_removido', alvo: quem, status: b.fonte, conjurador: b.conjurador, motivo: 'usado' });
  }
}

/** Paralisado, atordoado, inconsciente e petrificado falham sozinhos nos TR de FOR e DES (PHB, apêndice A). */
const FALHA_EM_FOR_E_DES = new Set(['paralyzed', 'stunned', 'unconscious', 'petrified', 'paralisado', 'atordoado', 'inconsciente', 'petrificado']);

/** O TR do alvo: o d20 (vantagem/desvantagem dos boosts e da magia), o bônus e os dados de boost (a Bênção). */
function rolaTr(ctx          , alvo        , atributo          , cd        , desvantagem = false,
  motivo                        = 'tr')          {
  const f = ficha(ctx, alvo);
  if ((atributo === 'for' || atributo === 'des') && (f.condicoes ?? []).some(c => FALHA_EM_FOR_E_DES.has(c))) {
    emite(ctx, { tipo: 'rolagem', motivo, quem: alvo, dados: [], total: 0, atributo, cd, passou: false, automatico: 'falha' });
    return false;
  }
  const boosts = boostsDe(ctx.reg, f).filter(b => b.em === 'tr' && (b.atributo === undefined || b.atributo === atributo));
  const vantagem = boosts.some(b => b.faz === 'vantagem'), desv = desvantagem || boosts.some(b => b.faz === 'desvantagem');
  const modo = vantagem === desv ? 'normal' : vantagem ? 'vantagem' : 'desvantagem';
  const d20 = rolaD20(ctx.rolar, modo);
  const bonus = bonusDeTr(f, atributo);
  const extras = boosts.filter(b => b.faz === 'dado_bonus').map(b => {
    const r = rolaExpressao(String(b.dado), ctx.rolar);
    return { fonte: b.fonte, expressao: r.expressao, dados: r.dados, total: r.total };
  });
  const total = d20.natural + bonus + extras.reduce((s, x) => s + x.total, 0);
  const passou = total >= cd;
  emite(ctx, { tipo: 'rolagem', motivo, quem: alvo, expressao: '1d20', dados: d20.faces, total, atributo, cd, passou, bonus,
    ...(extras.length ? { extras } : {}), ...(modo !== 'normal' ? { vantagem: modo } : {}) });
  consomeUmaVez(ctx, alvo, boosts.filter(b => b.faz === 'dado_bonus'));
  return passou;
}

/** O ataque de magia do conjurador contra o alvo: d20 + bônus + os dados de boost contra a CA com os boosts. */
function rolaAtaque(ctx          , alvo        )                                                   {
  const quem = ficha(ctx, ctx.conjurador), f = ficha(ctx, alvo);
  const boosts = boostsDe(ctx.reg, quem).filter(b => b.em === 'ataque');
  // O que o ALVO impõe a quem o ataca (`em: ataque_contra`: a desvantagem do Borrão).
  const contra = boostsDe(ctx.reg, f).filter(b => b.em === 'ataque_contra');
  const vantagem = boosts.some(b => b.faz === 'vantagem') || contra.some(b => b.faz === 'vantagem');
  const desv = boosts.some(b => b.faz === 'desvantagem') || contra.some(b => b.faz === 'desvantagem');
  const d20 = rolaD20(ctx.rolar, vantagem === desv ? 'normal' : vantagem ? 'vantagem' : 'desvantagem');
  const extras = boosts.filter(b => b.faz === 'dado_bonus').map(b => {
    const r = rolaExpressao(String(b.dado), ctx.rolar);
    return { fonte: b.fonte, expressao: r.expressao, dados: r.dados, total: r.total };
  });
  const total = d20.natural + ctx.ataque + extras.reduce((s, x) => s + x.total, 0), ca = caEfetiva(ctx.reg, f);
  const critico = d20.natural === 20, acertou = critico || (d20.natural !== 1 && total >= ca);
  emite(ctx, { tipo: 'rolagem', motivo: 'ataque', quem: ctx.conjurador, alvos: [alvo], expressao: '1d20', dados: d20.faces,
    total, bonus: ctx.ataque, ca, acertou, critico, ...(extras.length ? { extras } : {}) });
  consomeUmaVez(ctx, ctx.conjurador, boosts.filter(b => b.faz === 'dado_bonus'));
  return { acertou, critico };
}

/** A concentração cai: o evento e cada status que ela sustentava, em qualquer ficha do retrato. As zonas o chamador
 *  tira pelo evento (as dele com `concentracao: true`). */
function encerraConcentracao(ctx          , quem        , motivo        )       {
  const f = ctx.fichas.get(quem);
  if (!f?.concentracao) return;
  emite(ctx, { tipo: 'concentracao', conjurador: quem, magia: f.concentracao.magia, estado: 'fim', motivo });
  for (const outro of [...ctx.fichas.values()]) for (const s of outro.status ?? []) {
    if (s.conjurador === quem && s.concentracao) emite(ctx, { tipo: 'status_removido', alvo: outro.id, status: s.id, conjurador: quem, motivo: 'fim_da_concentracao' });
  }
}

/** O dano no alvo: a metade (antes da defesa), a imunidade à magia (Escudo × Mísseis), a defesa, os PV temporários; depois
 *  o que sai ao cair (`remove_quando: alvo_caiu`) e o TR de concentração (CD = máx(10, metade do dano), PHB p. 203). */
function emiteDano(ctx          , alvo        , bruto        , metade         , tipoDeDano        )       {
  const f = ficha(ctx, alvo), tipo = tipoCanonico(tipoDeDano);
  const antesDaDefesa = metade ? Math.floor(bruto / 2) : bruto;
  const imuneAMagia = boostsDe(ctx.reg, f).some(b => b.faz === 'imune_a_magia' && b.magia === ctx.origem);
  const { final, mitigacao } = imuneAMagia ? { final: 0, mitigacao: 'imune_a_magia'          } : mitiga(ctx.reg, f, antesDaDefesa, tipo);
  const pvTempAntes = f.pvTemp ?? 0, absorvido = Math.min(pvTempAntes, final);
  const pvDepois = Math.max(0, f.pv - (final - absorvido)), caiu = f.pv > 0 && pvDepois === 0;
  emite(ctx, { tipo: 'dano', alvo, fonte: ctx.conjurador, magia: ctx.origem, tipoDeDano: tipo, bruto, metade, antesDaDefesa, final,
    mitigacao, pvAntes: f.pv, pvTempAntes, pvDepois, pvTempDepois: pvTempAntes - absorvido, caiu });
  if (caiu) {
    for (const s of ficha(ctx, alvo).status ?? []) {
      if (ctx.reg.status.get(s.id)?.remove_quando?.includes('alvo_caiu')) emite(ctx, { tipo: 'status_removido', alvo, status: s.id, conjurador: s.conjurador, motivo: 'alvo_caiu' });
    }
    encerraConcentracao(ctx, alvo, 'caiu');
  } else if (final > 0 && ficha(ctx, alvo).concentracao) {
    if (!rolaTr(ctx, alvo, 'con', Math.max(10, Math.floor(final / 2)), false, 'concentracao')) encerraConcentracao(ctx, alvo, 'falhou_tr');
  }
}

/** Aplica um status (e anuncia as ações que ele concede). */
function aplicaStatus(ctx          , portador        , ef        )       {
  const id = String(ef.id), def = ctx.reg.status.get(id) ?? recusa(`status desconhecido: ${id}`);
  ficha(ctx, portador);
  const params = resolve(ef.params ?? {}, ctx.params)          ;
  const duracao                      = ef.ate ? { ate: String(ef.ate) } : ef.turnos !== undefined ? { turnos: numero(ef.turnos, ctx.params) }
    : ctx.duracaoPadrao ? resolve(ctx.duracaoPadrao, ctx.params)            : undefined;
  emite(ctx, { tipo: 'status_aplicado', alvo: portador, status: id, nome: def.nome, conjurador: ctx.conjurador,
    ...(ctx.origem ? { magia: ctx.origem } : {}), ...(Object.keys(params).length ? { params } : {}), ...(duracao ? { duracao } : {}),
    concentracao: ctx.concentracao, boosts: (def.boosts ?? []).map(b => resolve(b, params)                           ),
    ...(def.tom ? { tom: def.tom } : {}) });
  for (const c of def.concede ?? []) emite(ctx, { tipo: 'acao_concedida', portador, acao: c.id, ...(c.nome ? { nome: c.nome } : {}),
    custo: c.custo, status: id, ...(ctx.origem ? { magia: ctx.origem } : {}) });
}

// ── Os efeitos de fábrica (o registro aceita mais) ───────────────────────────────────────────────────────────────
/**
 * Quantas vezes o efeito cai neste alvo quando `distribui` reparte N peças (os dardos dos Mísseis Mágicos): o alvo
 * repetido na lista leva uma peça por vez que aparece (a lista inteira tem de somar N); sem repetição, as N peças se
 * dividem por igual, e as que sobram vão aos primeiros da lista.
 */
function vezesNoAlvo(ctx          , alvo        , pecas        )         {
  const lista = (ctx.entrada.alvos ?? []).map(a => a.id), unicos = [...new Set(lista)];
  if (lista.length !== unicos.length) {
    if (lista.length !== pecas) recusa(`reparta os ${pecas} entre os alvos (a lista tem ${lista.length})`);
    return lista.filter(id => id === alvo).length;
  }
  const i = unicos.indexOf(alvo), n = Math.max(1, unicos.length);
  return Math.floor(pecas / n) + (i >= 0 && i < pecas % n ? 1 : 0);
}

const EFEITOS_DE_FABRICA                                             = {
  dano: (ctx, ef, alvo) => {
    if (!alvo) return;
    const dados = String(resolve(ef.dados, ctx.params)), chave = ef.rolagem === undefined ? null : String(ef.rolagem);
    const critico = ctx.critico.has(alvo);
    const vezes = ef.distribui !== undefined ? vezesNoAlvo(ctx, alvo, numero(ef.distribui, ctx.params)) : 1;
    for (let i = 0; i < vezes; i++) {
      let rolado = chave ? ctx.compartilhados.get(chave) : undefined;
      if (!rolado) {
        rolado = rolaExpressao(dados, ctx.rolar, critico);
        if (chave) ctx.compartilhados.set(chave, rolado);
        emite(ctx, { tipo: 'rolagem', motivo: 'dano', quem: ctx.conjurador, expressao: rolado.expressao, dados: rolado.dados,
          total: rolado.total, ...(chave ? {} : { alvos: [alvo] }), ...(critico ? { critico: true } : {}) });
      }
      emiteDano(ctx, alvo, rolado.total, !!ef.metade, String(resolve(ef.tipo, ctx.params)));
    }
  },
  /** A cura: os dados (+ o mod. de conjuração com `soma_mod`) até o PV máximo. `exceto_tags` (morto-vivo, constructo) = sem
   *  efeito nele. `rolagem` (uma chave) = a mesma rolagem para todos os alvos. */
  cura: (ctx, ef, alvo) => {
    const quem = ef.alvo === 'conjurador' ? ctx.conjurador : alvo;
    if (!quem) return;
    const f = ficha(ctx, quem);
    const barrada = (Array.isArray(ef.exceto_tags) ? ef.exceto_tags.map(String) : []).find(t => f.tags?.includes(t));
    const modC = ef.soma_mod ? ctx.modConj : 0;
    if (barrada) {
      emite(ctx, { tipo: 'cura', alvo: quem, fonte: ctx.conjurador, magia: ctx.origem, bruto: 0, mod: 0, quantia: 0, pvAntes: f.pv,
        pvDepois: f.pv, semEfeito: barrada });
      return;
    }
    const chave = ef.rolagem === undefined ? null : String(ef.rolagem);
    let rolado = chave ? ctx.compartilhados.get(chave) : undefined;
    if (!rolado) {
      rolado = rolaExpressao(String(resolve(ef.dados, ctx.params)), ctx.rolar);
      if (chave) ctx.compartilhados.set(chave, rolado);
      emite(ctx, { tipo: 'rolagem', motivo: 'cura', quem: ctx.conjurador, expressao: rolado.expressao, dados: rolado.dados,
        total: rolado.total, ...(chave ? {} : { alvos: [quem] }) });
    }
    const quantia = Math.max(0, rolado.total + modC), pvDepois = Math.min(f.pvMax, f.pv + quantia);
    emite(ctx, { tipo: 'cura', alvo: quem, fonte: ctx.conjurador, magia: ctx.origem, bruto: rolado.total, mod: modC, quantia,
      pvAntes: f.pv, pvDepois });
  },
  status: (ctx, ef, alvo) => {
    const portador = ef.alvo === 'conjurador' ? ctx.conjurador : alvo;
    if (portador) aplicaStatus(ctx, portador, ef);
  },
  zona: (ctx, ef) => {
    const id = String(ef.id), def = ctx.reg.zonas.get(id) ?? recusa(`zona desconhecida: ${id}`);
    const turnos = ef.turnos !== undefined ? numero(ef.turnos, ctx.params) : ctx.duracaoPadrao?.turnos !== undefined
      ? numero(ctx.duracaoPadrao.turnos, ctx.params) : undefined;
    emite(ctx, { tipo: 'zona_criada', instancia: `${id}:${ctx.conjurador}:${ctx.entrada.rodada ?? 0}`, zona: id, nome: def.nome,
      magia: ctx.origem, conjurador: ctx.conjurador, ...(ctx.ponto ? { centro: ctx.ponto } : {}), forma: def.forma, raio_m: def.raio_m,
      ...(def.altura_m ? { altura_m: def.altura_m } : {}), params: resolve(ef.params ?? {}, ctx.params)          , cd: ctx.cd,
      circulo: ctx.circulo, ...(turnos !== undefined ? { duracao: { turnos } } : {}), concentracao: ctx.concentracao,
      ...(def.movel ? { movel: def.movel } : {}) });
  },
  superficie: (ctx, ef) => {
    emite(ctx, { tipo: 'superficie_criada', magia: ctx.origem, elemento: String(resolve(ef.elemento, ctx.params)),
      ...(ctx.ponto ? { centro: ctx.ponto } : {}), ...(ctx.magia?.mira.raio_m ? { raio_m: ctx.magia.mira.raio_m } : {}) });
  },
  /** O Escudo: o ataque que disparou a reação contra a CA de agora (o 20 natural acerta sempre). */
  reavaliar_ataque: (ctx) => {
    const a = ctx.entrada.interrupcao?.ataque;
    if (!a) return;
    const caDepois = caEfetiva(ctx.reg, ficha(ctx, ctx.conjurador));
    emite(ctx, { tipo: 'interrupcao_resolvida', interrupcao: ctx.magia?.interrupcao?.quando ?? 'interrupcao', quem: ctx.conjurador,
      magia: ctx.origem, ataque: a.total, ...(a.natural !== undefined ? { natural: a.natural } : {}), ...(a.atacante ? { atacante: a.atacante } : {}),
      caAntes: ctx.caAntes, caDepois, acertoMantido: a.natural === 20 || a.total >= caDepois });
  },
  /** A marca muda de alvo (Bruxaria): sai de quem a tinha (deste conjurador) e entra no novo, com os params de quem concede. */
  mover_status: (ctx, ef, alvo) => {
    if (!alvo) return recusa('escolha um alvo');
    const id = String(ef.status);
    for (const f of [...ctx.fichas.values()]) for (const s of f.status ?? []) {
      if (s.id === id && s.conjurador === ctx.conjurador) emite(ctx, { tipo: 'status_removido', alvo: f.id, status: id, conjurador: ctx.conjurador, motivo: 'movida' });
    }
    aplicaStatus(ctx, alvo, { faz: 'status', id, ...(ef.params ? { params: ef.params } : {}) });
  },
  /** A zona móvel vai ao ponto (Raio Lunar: até 18 m da posição atual). */
  mover_zona: (ctx, ef) => {
    const z = ctx.entrada.zona;
    if (!z || z.zona !== ef.zona || z.conjurador !== ctx.conjurador) return recusa('esta zona não é sua');
    const para = ctx.ponto ?? recusa('escolha o ponto');
    const def = ctx.reg.zonas.get(String(ef.zona));
    if (def?.movel && z.centro && distancia(z.centro, para) > def.movel.alcance_m) return recusa('longe demais');
    emite(ctx, { tipo: 'zona_movida', instancia: z.instancia, zona: z.zona, ...(z.centro ? { de: z.centro } : {}), para });
  },
};

/** As condições de fábrica (`se`, `desvantagem_se`). `do: "portador"` = só o status posto por quem testa. */
const temStatus = (f                   , c          , portador        )          =>
  !!f?.status?.some(s => s.id === c.status && (c.do !== 'portador' || s.conjurador === portador));
const CONDICOES_DE_FABRICA                                            = {
  alvo_tem_status: (ctx, c, s) => temStatus(s.alvo ? ctx.fichas.get(s.alvo) : undefined, c, s.portador),
  ninguem_vivo_com_status: (ctx, c, s) => ![...ctx.fichas.values()].some(f => f.pv > 0 && temStatus(f, c, s.portador)),
  alvo_tem_tag: (ctx, c, s) => !!(s.alvo && ctx.fichas.get(s.alvo)?.tags?.includes(String(c.tag))),
  nao: (ctx, c, s) => !testa(ctx, c.condicao            , s),
};
function testa(ctx          , c          , sujeito                                               )          {
  const t = ctx.reg.condicoes.get(c.teste) ?? recusa(`teste de condição desconhecido: ${c.teste}`);
  return t(ctx, c, sujeito);
}

function criaRegistro()           {
  return {
    magias: new Map(), status: new Map(), zonas: new Map(),
    efeitos: new Map(Object.entries(EFEITOS_DE_FABRICA)), condicoes: new Map(Object.entries(CONDICOES_DE_FABRICA)),
    boosts: new Set(['dado_bonus', 'ca', 'ca_base', 'ca_minima', 'imune_a_magia', 'vantagem', 'desvantagem', 'resistencia']),
    gatilhos: new Set(['ao_acertar', 'ao_entrar', 'inicio_da_vez', 'fim_da_vez', 'ao_sair', 'ao_levar_dano']),
    tiposDeMira: new Set(['alvos', 'si', 'area', 'ponto']),
  };
}
const nomesDoRegistro = (reg          )                  => ({
  efeitos: new Set(reg.efeitos.keys()), boosts: reg.boosts, condicoes: new Set(reg.condicoes.keys()),
  status: new Set(reg.status.keys()), zonas: new Set(reg.zonas.keys()), gatilhos: reg.gatilhos, tiposDeMira: reg.tiposDeMira,
});
/** Valida e registra um pacote (a magia, os status e as zonas dele). Inválido = erro com a lista. */
function registraPacote(reg          , p               )       {
  const erros = validaPacote(p, nomesDoRegistro(reg));
  if (erros.length) throw new Error(`definição inválida (${p.magia?.id}):\n- ${erros.join('\n- ')}`);
  for (const s of p.status ?? []) reg.status.set(s.id, s);
  for (const z of p.zonas ?? []) reg.zonas.set(z.id, z);
  reg.magias.set(p.magia.id, p.magia);
}

// ── A rolagem por alvo e os efeitos por gatilho (o mesmo para a magia e para a aura da zona) ─────────────────────
function resolveRolagemEEfeitos(ctx          , rolagem                     , efeitos                   , ids                   )       {
  for (const id of ids) {
    if (rolagem?.tipo === 'tr' && rolagem.atributo) {
      const desv = rolagem.desvantagem_se ? testa(ctx, rolagem.desvantagem_se, { portador: ctx.conjurador, alvo: id }) : false;
      ctx.resultado.set(id, rolaTr(ctx, id, rolagem.atributo, ctx.cd, desv) ? 'sucesso' : 'falha');
    } else if (rolagem?.tipo === 'ataque') {
      const r = rolaAtaque(ctx, id);
      ctx.resultado.set(id, r.acertou ? 'acerto' : 'erro');
      if (r.critico) ctx.critico.add(id);
    }
  }
  const executa = (ef        , alvo               ) => (ctx.reg.efeitos.get(ef.faz) ?? recusa(`efeito desconhecido: ${ef.faz}`))(ctx, ef, alvo);
  for (const ef of efeitos) {
    const quando = ef.quando ?? 'sempre';
    if (ef.alvo === 'conjurador' || ef.alvo === 'ponto') {
      if (quando === 'sempre') executa(ef, ef.alvo === 'conjurador' ? ctx.conjurador : null);
      continue;
    }
    for (const id of ids) if (quando === 'sempre' || ctx.resultado.get(id) === quando) executa(ef, id);
  }
}

// ── Os modos ────────────────────────────────────────────────────────────────────────────────────────────────────
function modoConjurar(ctx          )       {
  const e = ctx.entrada, conj = ficha(ctx, ctx.conjurador);
  const m = ctx.reg.magias.get(e.magia ?? '') ?? recusa(`magia desconhecida: ${String(e.magia)}`);
  const circulo = Math.floor(e.circulo ?? m.nivel);
  if (m.nivel > 0 && (circulo < m.nivel || circulo > 9)) recusa(`espaço de ${circulo}º círculo não serve (a magia é de ${m.nivel}º)`);
  if (m.escolha && (!e.escolha || !m.escolha.opcoes.includes(e.escolha))) recusa(`escolha ${m.escolha.pergunta}: ${m.escolha.opcoes.join(', ')}`);
  ctx.magia = m; ctx.origem = m.id; ctx.circulo = m.nivel === 0 ? 0 : circulo; ctx.concentracao = !!m.concentracao;
  ctx.params = { ...paramsDoNivel(m, circulo), circulo, ...(e.escolha ? { escolha: e.escolha } : {}) };
  ctx.duracaoPadrao = m.duracao; ctx.ponto = e.ponto;
  const alvosDados = [...new Set((e.alvos ?? []).map(a => a.id))];
  const longe = (p        ) => !!(m.mira.alcance_m && conj.posicao && p && distancia(conj.posicao, p) > m.mira.alcance_m);
  let ids          ;
  if (m.mira.tipo === 'si') ids = [conj.id];
  else if (m.mira.tipo === 'alvos') {
    const n = numero(m.mira.n ?? 1, ctx.params);
    if (!alvosDados.length) recusa('escolha um alvo');
    if (alvosDados.length > n) recusa(`no máximo ${n} ${n === 1 ? 'alvo' : 'alvos'} neste espaço`);
    if (alvosDados.some(id => longe(ficha(ctx, id).posicao))) recusa('longe demais');
    ids = alvosDados;
  } else {
    if (longe(e.ponto)) recusa('longe demais');
    const raio = m.mira.raio_m;
    ids = m.mira.tipo === 'area' ? alvosDados.filter(id => {
      const p = ficha(ctx, id).posicao;
      return !(raio && e.ponto && p) || distancia(e.ponto, p) <= raio;
    }) : [];
  }
  emite(ctx, { tipo: 'conjuracao', magia: m.id, nome: m.nome, conjurador: conj.id, circulo: ctx.circulo, custo: m.custo, alvos: ids,
    ...(e.ponto ? { ponto: e.ponto } : {}), ...(e.escolha ? { escolha: e.escolha } : {}) });
  if (m.concentracao) {
    encerraConcentracao(ctx, conj.id, 'nova_magia');
    emite(ctx, { tipo: 'concentracao', conjurador: conj.id, magia: m.id, estado: 'inicio' });
  }
  resolveRolagemEEfeitos(ctx, m.rolagem, m.efeitos, ids);
}

function modoZona(ctx          )       {
  const e = ctx.entrada, z = e.zona ?? recusa('qual zona?');
  const def = ctx.reg.zonas.get(z.zona) ?? recusa(`zona desconhecida: ${z.zona}`);
  const momento = e.momento ?? '';
  if (!def.aura.gatilhos.includes(momento)) recusa(`a zona não dispara em "${momento}"`);
  ctx.origem = z.magia; ctx.conjurador = z.conjurador; ctx.cd = z.cd; ctx.circulo = z.circulo; ctx.params = z.params ?? {};
  const ids = [...new Set((e.alvos ?? []).map(a => a.id))];
  emite(ctx, { tipo: 'zona_disparada', instancia: z.instancia, zona: z.zona, momento, alvos: ids });
  resolveRolagemEEfeitos(ctx, def.aura.rolagem, def.aura.efeitos, ids);
}

function modoAcaoConcedida(ctx          )       {
  const e = ctx.entrada, portador = ficha(ctx, ctx.conjurador), acao = e.acao ?? recusa('qual ação?');
  const achado = (portador.status ?? []).flatMap(s => (ctx.reg.status.get(s.id)?.concede ?? []).filter(c => c.id === acao).map(c => ({ s, c })))[0]
    ?? recusa('ação não concedida agora');
  const alvo = e.alvos?.[0]?.id;
  if (achado.c.se && !testa(ctx, achado.c.se, { portador: portador.id, alvo })) recusa('a condição da ação não vale agora');
  ctx.origem = achado.s.magia ?? ''; ctx.concentracao = !!achado.s.concentracao; ctx.duracaoPadrao = achado.s.duracao; ctx.ponto = e.ponto;
  ctx.params = { ...(achado.s.params ?? {}), ...(e.escolha ? { escolha: e.escolha } : {}) };
  emite(ctx, { tipo: 'acao_usada', portador: portador.id, acao, custo: achado.c.custo, status: achado.s.id });
  for (const ef of achado.c.efeitos) (ctx.reg.efeitos.get(ef.faz) ?? recusa(`efeito desconhecido: ${ef.faz}`))(ctx, ef, ef.alvo === 'conjurador' ? portador.id : alvo ?? null);
}

function modoGatilho(ctx          )       {
  const e = ctx.entrada, portador = ficha(ctx, ctx.conjurador), gatilho = e.gatilho ?? recusa('qual gatilho?');
  const alvo = e.alvos?.[0]?.id;
  if (alvo && e.critico) ctx.critico.add(alvo);
  for (const s of portador.status ?? []) for (const pa of ctx.reg.status.get(s.id)?.passivas ?? []) {
    if (pa.gatilho !== gatilho || (pa.se && !testa(ctx, pa.se, { portador: portador.id, alvo }))) continue;
    ctx.origem = s.magia ?? ''; ctx.params = s.params ?? {};
    emite(ctx, { tipo: 'passiva_disparada', portador: portador.id, status: s.id, gatilho, alvo: alvo ?? '' });
    for (const ef of pa.efeitos) (ctx.reg.efeitos.get(ef.faz) ?? recusa(`efeito desconhecido: ${ef.faz}`))(ctx, ef, ef.alvo === 'conjurador' ? portador.id : alvo ?? null);
  }
}

/** Executa a entrada com o `rolar` e o registro dados. A recusa (regra do jogo) vira o evento `recusa` e o retrato volta igual. */
function executa(entrada         , rolar         , reg          )        {
  const fichas = new Map               ();
  for (const f of [entrada.conjurador, ...(entrada.alvos ?? []), ...(entrada.cena ?? [])]) if (f && !fichas.has(f.id)) fichas.set(f.id, f);
  const originais = [...fichas.values()];
  const conj = entrada.conjurador;
  if (!conj || typeof conj.id !== 'string') return { eventos: [{ tipo: 'recusa', motivo: 'sem conjurador' }], estadoNovo: { fichas: originais } };
  const atributo = conj.atributoDeConjuracao, modDeConjuracao = atributo ? conj.mods?.[atributo] ?? 0 : 0;
  const ctx           = { reg, rolar, entrada, eventos: [], fichas, origem: '', conjurador: conj.id, circulo: entrada.circulo ?? 0,
    params: {}, cd: conj.cd ?? 8 + (conj.prof ?? 0) + modDeConjuracao, ataque: conj.ataqueMagico ?? (conj.prof ?? 0) + modDeConjuracao,
    concentracao: false, resultado: new Map(), critico: new Set(), compartilhados: new Map(), caAntes: caEfetiva(reg, conj),
    modConj: modDeConjuracao };
  try {
    const modo = entrada.modo ?? 'conjurar';
    if (modo === 'conjurar') modoConjurar(ctx);
    else if (modo === 'zona') modoZona(ctx);
    else if (modo === 'acao_concedida') modoAcaoConcedida(ctx);
    else if (modo === 'gatilho') modoGatilho(ctx);
    else recusa(`modo desconhecido: ${String(modo)}`);
  } catch (erro) {
    if (ehRecusa(erro)) return { eventos: [{ tipo: 'recusa', motivo: erro.recusa }], estadoNovo: { fichas: originais } };
    throw erro;
  }
  return { eventos: ctx.eventos, estadoNovo: { fichas: [...ctx.fichas.values()] } };
}
return { resolve, paramsDoNivel, boostsDe, caEfetiva, tipoCanonico, rolaTr, encerraConcentracao, emiteDano, testa, criaRegistro, nomesDoRegistro, registraPacote, executa };
})();
__m["src/jogo/regras/magias/defs/bless.json"] = (function () {
return { default: {"magia":{"id":"bless","nome":"Bênção","nivel":1,"escola":"encantamento","custo":{"acao":1,"espaco":1},"concentracao":true,"duracao":{"turnos":10},"mira":{"tipo":"alvos","n":"$n","alcance_m":9,"quem":"aliados"},"params":{"n":3},"porNivel":{"2":{"n":4},"3":{"n":5},"4":{"n":6},"5":{"n":7},"6":{"n":8},"7":{"n":9},"8":{"n":10},"9":{"n":11}},"efeitos":[{"quando":"sempre","faz":"status","id":"abencoado"}],"notas":["PHB: até 3 criaturas a 30 ft, +1 por espaço acima do 1º; +1d4 nas jogadas de ataque e nos TR; concentração, 1 min.","BG3: Target_Bless, AmountOfTargets 3 → 8 (espaço 6); a tabela segue até o 9º.","Lafiga hoje (magiasDeCirculo.ts, caminho fixo): os mesmos +1d4 (duracoesNoCombate `bencao`), mas os alvos ficam em 3."]},"status":[{"id":"abencoado","nome":"Abençoado","tom":"bom","boosts":[{"faz":"dado_bonus","em":"ataque","dado":"1d4"},{"faz":"dado_bonus","em":"tr","dado":"1d4"}]}]} };
})();
__m["src/jogo/regras/magias/defs/fireball.json"] = (function () {
return { default: {"magia":{"id":"fireball","nome":"Bola de Fogo","nivel":3,"escola":"evocacao","custo":{"acao":1,"espaco":3},"mira":{"tipo":"area","alcance_m":45,"raio_m":6,"forma":"esfera"},"rolagem":{"tipo":"tr","atributo":"des"},"params":{"dano":"8d6"},"porNivel":{"4":{"dano":"9d6"},"5":{"dano":"10d6"},"6":{"dano":"11d6"},"7":{"dano":"12d6"},"8":{"dano":"13d6"},"9":{"dano":"14d6"}},"efeitos":[{"quando":"falha","faz":"dano","dados":"$dano","tipo":"fogo","rolagem":"explosao"},{"quando":"sucesso","faz":"dano","dados":"$dano","tipo":"fogo","metade":true,"rolagem":"explosao"},{"quando":"sempre","alvo":"ponto","faz":"superficie","elemento":"fogo"}],"notas":["PHB: 150 ft, esfera de 20 ft, TR de DES, 8d6 de fogo, metade no sucesso, +1d6 por espaço acima do 3º; incendeia o inflamável.","A metade NÃO é regra do motor: é o segundo efeito, no `sucesso` (como o SpellFail do BG3). Os dois leem a mesma rolagem (`explosao`): um dado só para todos.","Lafiga hoje (magiasDeCirculo.ts, caminho fixo): os mesmos números pelo spellRuntimeProfiles; o raio sai do VFX (BOLA_DE_FOGO.area). A Evasão do ladino ainda não está no núcleo."]}} };
})();
__m["src/jogo/regras/magias/defs/hex.json"] = (function () {
return { default: {"magia":{"id":"hex","nome":"Bruxaria","nivel":1,"escola":"encantamento","custo":{"bonus":1,"espaco":1},"concentracao":true,"duracao":{"turnos":"$turnos"},"mira":{"tipo":"alvos","n":1,"alcance_m":27,"quem":"qualquer"},"escolha":{"pergunta":"atributo","opcoes":["for","des","con","int","sab","car"]},"params":{"turnos":600},"porNivel":{"3":{"turnos":4800},"5":{"turnos":14400}},"efeitos":[{"quando":"sempre","faz":"status","id":"marca_bruxaria","params":{"atributo":"$escolha"}},{"quando":"sempre","alvo":"conjurador","faz":"status","id":"dono_bruxaria","params":{"atributo":"$escolha"}}],"notas":["PHB: ação bônus, 90 ft, concentração até 1 h (3º–4º: 8 h; 5º+: 24 h); +1d6 necrótico a cada acerto do conjurador no alvo; desvantagem nos testes do atributo escolhido; o alvo caiu → ação bônus para mudar a marca.","BG3: três peças — HEX_<ATRIBUTO> no alvo, HEX_OWNER (a passiva) no conjurador e Target_Hex_Reapply (a ação concedida).","Lafiga hoje (estadosDaMagia `bruxaria`): o +1d6 e o remarcar funcionam; falta a desvantagem no atributo (aqui é o boost `desvantagem em teste`) e a duração fica em 600 rodadas em qualquer espaço."]},"status":[{"id":"marca_bruxaria","nome":"Marca da Bruxaria","tom":"ruim","boosts":[{"faz":"desvantagem","em":"teste","atributo":"$atributo"}],"remove_quando":["alvo_caiu"]},{"id":"dono_bruxaria","nome":"Bruxaria (conjurador)","tom":"bom","passivas":[{"gatilho":"ao_acertar","se":{"teste":"alvo_tem_status","status":"marca_bruxaria","do":"portador"},"efeitos":[{"faz":"dano","dados":"1d6","tipo":"necrotico"}]}],"concede":[{"id":"mover_bruxaria","nome":"Mover a Bruxaria","custo":{"bonus":1},"se":{"teste":"ninguem_vivo_com_status","status":"marca_bruxaria","do":"portador"},"efeitos":[{"faz":"mover_status","status":"marca_bruxaria","params":{"atributo":"$atributo"}}]}]}]} };
})();
__m["src/jogo/regras/magias/defs/shield.json"] = (function () {
return { default: {"magia":{"id":"shield","nome":"Escudo Arcano","nivel":1,"escola":"abjuracao","custo":{"reacao":1,"espaco":1},"mira":{"tipo":"si"},"interrupcao":{"quando":"fui_atingido_por_ataque","pergunta_ao_jogador":true},"efeitos":[{"quando":"sempre","alvo":"conjurador","faz":"status","id":"escudo_arcano","ate":"inicio_da_vez_do_conjurador"},{"quando":"sempre","alvo":"conjurador","faz":"reavaliar_ataque"}],"notas":["PHB: reação ao ser atingido por um ataque ou alvo de Mísseis Mágicos; +5 de CA até o início da sua próxima vez, valendo contra o ataque que disparou; sem dano dos Mísseis.","O ataque vem na entrada (`interrupcao.ataque`); o `reavaliar_ataque` confere o total contra a CA nova (o 20 natural acerta sempre).","Lafiga hoje (reacoesMagicas.ts + duracoesNoCombate `escudo-arcano`): os mesmos +5 por 1 rodada e os Mísseis anulados; não sobe de nível."]},"status":[{"id":"escudo_arcano","nome":"Escudo Arcano","tom":"bom","boosts":[{"faz":"ca","valor":5},{"faz":"imune_a_magia","magia":"magic-missile"}],"remove_quando":["inicio_da_vez_do_conjurador"]}]} };
})();
__m["src/jogo/regras/magias/defs/moonbeam.json"] = (function () {
return { default: {"magia":{"id":"moonbeam","nome":"Raio Lunar","nivel":2,"escola":"evocacao","custo":{"acao":1,"espaco":2},"concentracao":true,"duracao":{"turnos":10},"mira":{"tipo":"ponto","alcance_m":36,"raio_m":1.5,"forma":"cilindro"},"params":{"dano":"2d10"},"porNivel":{"3":{"dano":"3d10"},"4":{"dano":"4d10"},"5":{"dano":"5d10"},"6":{"dano":"6d10"},"7":{"dano":"7d10"},"8":{"dano":"8d10"},"9":{"dano":"9d10"}},"efeitos":[{"quando":"sempre","alvo":"ponto","faz":"zona","id":"raio_lunar","params":{"dano":"$dano"}},{"quando":"sempre","alvo":"conjurador","faz":"status","id":"dono_raio_lunar"}],"notas":["PHB: 120 ft, cilindro de 5 ft de raio e 40 ft de altura, concentração 1 min; ao entrar pela 1ª vez no turno ou começar a vez dentro: TR de CON, 2d10 radiante, metade no sucesso (metamorfo com desvantagem); +1d10 por espaço acima do 2º; ação para mover até 60 ft.","BG3: não é superfície — invoca um objeto invisível com a aura MOONBEAM_AURA, e mover é a ação concedida Target_Moonbeam_Move.","Lafiga hoje (zonasDaMagia `raio-lunar`): os mesmos números, uma vez por turno, móvel com a ação (60 ft); falta a desvantagem do metamorfo."]},"zonas":[{"id":"raio_lunar","nome":"Raio Lunar","forma":"cilindro","raio_m":1.5,"altura_m":12,"movel":{"alcance_m":18},"aura":{"gatilhos":["ao_entrar","inicio_da_vez"],"uma_vez_por_turno":true,"rolagem":{"tipo":"tr","atributo":"con","desvantagem_se":{"teste":"alvo_tem_tag","tag":"metamorfo"}},"efeitos":[{"quando":"falha","faz":"dano","dados":"$dano","tipo":"radiante"},{"quando":"sucesso","faz":"dano","dados":"$dano","tipo":"radiante","metade":true}]}}],"status":[{"id":"dono_raio_lunar","nome":"Raio Lunar (conjurador)","tom":"bom","concede":[{"id":"mover_raio_lunar","nome":"Mover o Raio Lunar","custo":{"acao":1},"efeitos":[{"faz":"mover_zona","zona":"raio_lunar"}]}]}]} };
})();
__m["src/jogo/regras/magias/defs/bane.json"] = (function () {
return { default: {"magia":{"id":"bane","nome":"Perdição","nivel":1,"escola":"encantamento","custo":{"acao":1,"espaco":1},"concentracao":true,"duracao":{"turnos":10},"mira":{"tipo":"alvos","n":"$n","alcance_m":9,"quem":"inimigos"},"rolagem":{"tipo":"tr","atributo":"car"},"params":{"n":3},"porNivel":{"2":{"n":4},"3":{"n":5},"4":{"n":6},"5":{"n":7},"6":{"n":8},"7":{"n":9},"8":{"n":10},"9":{"n":11}},"efeitos":[{"quando":"falha","faz":"status","id":"perdicao"}],"notas":["PHB: até 3 criaturas a 30 ft, TR de CAR; na falha, −1d4 nas jogadas de ataque e nos TR; concentração, 1 min; +1 alvo por espaço acima do 1º.","BG3: Target_Bane, o mesmo −1d4 (o boost RollBonus negativo).","Lafiga hoje (PartyBuffPanel `bane`, createBaneBuff): o −1d4 no ataque e no TR, posto à mão no painel."]},"status":[{"id":"perdicao","nome":"Perdição","tom":"ruim","boosts":[{"faz":"dado_bonus","em":"ataque","dado":"-1d4"},{"faz":"dado_bonus","em":"tr","dado":"-1d4"}]}]} };
})();
__m["src/jogo/regras/magias/defs/shield-of-faith.json"] = (function () {
return { default: {"magia":{"id":"shield-of-faith","nome":"Escudo da Fé","nivel":1,"escola":"abjuracao","custo":{"bonus":1,"espaco":1},"concentracao":true,"duracao":{"turnos":100},"mira":{"tipo":"alvos","n":1,"alcance_m":18,"quem":"aliados"},"efeitos":[{"quando":"sempre","faz":"status","id":"escudo_da_fe"}],"notas":["PHB: ação bônus, uma criatura a 60 ft, +2 de CA; concentração, até 10 min. Não sobe de nível.","BG3: Target_ShieldOfFaith, AC(2).","Lafiga hoje: os +2 de CA pelo spellRuntimeProfiles (buff de CA)."]},"status":[{"id":"escudo_da_fe","nome":"Escudo da Fé","tom":"bom","boosts":[{"faz":"ca","valor":2}]}]} };
})();
__m["src/jogo/regras/magias/defs/mage-armor.json"] = (function () {
return { default: {"magia":{"id":"mage-armor","nome":"Armadura Arcana","nivel":1,"escola":"abjuracao","custo":{"acao":1,"espaco":1},"duracao":{"turnos":4800},"mira":{"tipo":"alvos","n":1,"alcance_m":1.5,"quem":"aliados"},"efeitos":[{"quando":"sempre","faz":"status","id":"armadura_arcana"}],"notas":["PHB: toque, uma criatura sem armadura; a CA base vira 13 + DES; 8 horas; acaba se vestir armadura.","BG3: Target_MageArmor, a CA base 13 + DES (sem armadura).","O núcleo não sabe da armadura vestida: o `ca_base` vale só se 13 + DES for maior que a CA de agora (quem tem armadura melhor não perde)."]},"status":[{"id":"armadura_arcana","nome":"Armadura Arcana","tom":"bom","boosts":[{"faz":"ca_base","valor":13,"mais":"des"}]}]} };
})();
__m["src/jogo/regras/magias/defs/barkskin.json"] = (function () {
return { default: {"magia":{"id":"barkskin","nome":"Pele de Árvore","nivel":2,"escola":"transmutacao","custo":{"acao":1,"espaco":2},"concentracao":true,"duracao":{"turnos":600},"mira":{"tipo":"alvos","n":1,"alcance_m":1.5,"quem":"aliados"},"efeitos":[{"quando":"sempre","faz":"status","id":"pele_de_arvore"}],"notas":["PHB: toque, a CA do alvo não fica abaixo de 16, seja qual for a armadura; concentração, até 1 hora.","BG3: Target_Barkskin, a CA mínima 16.","O piso vale depois de somar os outros status (o `ca_minima`)."]},"status":[{"id":"pele_de_arvore","nome":"Pele de Árvore","tom":"bom","boosts":[{"faz":"ca_minima","valor":16}]}]} };
})();
__m["src/jogo/regras/magias/defs/blur.json"] = (function () {
return { default: {"magia":{"id":"blur","nome":"Borrão","nivel":2,"escola":"ilusao","custo":{"acao":1,"espaco":2},"concentracao":true,"duracao":{"turnos":10},"mira":{"tipo":"si"},"efeitos":[{"quando":"sempre","alvo":"conjurador","faz":"status","id":"borrao"}],"notas":["PHB: o seu corpo fica borrado; quem ataca você tem desvantagem (menos quem não depende da visão); concentração, até 1 min.","BG3: Self_Blur, a desvantagem para quem ataca.","A visão às cegas e a visão verdadeira ainda não estão no núcleo: a desvantagem vale contra todos."]},"status":[{"id":"borrao","nome":"Borrão","tom":"bom","boosts":[{"faz":"desvantagem","em":"ataque_contra"}]}]} };
})();
__m["src/jogo/regras/magias/defs/resistance.json"] = (function () {
return { default: {"magia":{"id":"resistance","nome":"Resistência","nivel":0,"escola":"abjuracao","custo":{"acao":1},"concentracao":true,"duracao":{"turnos":10},"mira":{"tipo":"alvos","n":1,"alcance_m":1.5,"quem":"aliados"},"efeitos":[{"quando":"sempre","faz":"status","id":"resistencia"}],"notas":["PHB: truque, toque; uma vez, antes de acabar, o alvo soma 1d4 num TR; concentração, até 1 min.","BG3: Target_Resistance, o +1d4 nos TR.","O d4 é de uso único (`uma_vez`): no primeiro TR o status sai."]},"status":[{"id":"resistencia","nome":"Resistência","tom":"bom","boosts":[{"faz":"dado_bonus","em":"tr","dado":"1d4","uma_vez":true}]}]} };
})();
__m["src/jogo/regras/magias/defs/blade-ward.json"] = (function () {
return { default: {"magia":{"id":"blade-ward","nome":"Proteção contra Lâminas","nivel":0,"escola":"abjuracao","custo":{"acao":1},"mira":{"tipo":"si"},"efeitos":[{"quando":"sempre","alvo":"conjurador","faz":"status","id":"protecao_contra_laminas","turnos":1}],"notas":["PHB: truque; até o fim da sua próxima vez, resistência ao dano de concussão, cortante e perfurante de ataques com arma.","BG3: Self_BladeWard, 2 rodadas.","Só arma (`so_arma`): o dano de magia do núcleo não passa por ela; a mesa e o motor leem para os ataques com arma."]},"status":[{"id":"protecao_contra_laminas","nome":"Proteção contra Lâminas","tom":"bom","boosts":[{"faz":"resistencia","tipo":"concussao","so_arma":true},{"faz":"resistencia","tipo":"cortante","so_arma":true},{"faz":"resistencia","tipo":"perfurante","so_arma":true}]}]} };
})();
__m["src/jogo/regras/magias/defs/stoneskin.json"] = (function () {
return { default: {"magia":{"id":"stoneskin","nome":"Pele de Pedra","nivel":4,"escola":"abjuracao","custo":{"acao":1,"espaco":4},"concentracao":true,"duracao":{"turnos":600},"mira":{"tipo":"alvos","n":1,"alcance_m":1.5,"quem":"aliados"},"efeitos":[{"quando":"sempre","faz":"status","id":"pele_de_pedra"}],"notas":["PHB: toque; resistência ao dano NÃO mágico de concussão, cortante e perfurante; concentração, até 1 hora.","BG3: Target_Stoneskin, a resistência física.","Não mágico (`nao_magico`): o dano de magia do núcleo nunca é; a mesa e o motor leem para os ataques sem magia."]},"status":[{"id":"pele_de_pedra","nome":"Pele de Pedra","tom":"bom","boosts":[{"faz":"resistencia","tipo":"concussao","nao_magico":true},{"faz":"resistencia","tipo":"cortante","nao_magico":true},{"faz":"resistencia","tipo":"perfurante","nao_magico":true}]}]} };
})();
__m["src/jogo/regras/magias/defs/magic-missile.json"] = (function () {
return { default: {"magia":{"id":"magic-missile","nome":"Mísseis Mágicos","nivel":1,"escola":"evocacao","custo":{"acao":1,"espaco":1},"mira":{"tipo":"alvos","n":"$dardos","alcance_m":36},"params":{"dardos":3},"porNivel":{"2":{"dardos":4},"3":{"dardos":5},"4":{"dardos":6},"5":{"dardos":7},"6":{"dardos":8},"7":{"dardos":9},"8":{"dardos":10},"9":{"dardos":11}},"efeitos":[{"quando":"sempre","faz":"dano","dados":"1d4+1","tipo":"energia","distribui":"$dardos"}],"notas":["PHB: 3 dardos a 120 ft, cada um acerta sozinho 1d4 + 1 de energia; +1 dardo por espaço acima do 1º; o Escudo anula.","BG3: Projectile_MagicMissile, um dado por dardo.","Os dardos: o alvo repetido na lista leva um por vez; sem repetição, dividem por igual e o resto vai aos primeiros. Cada dardo é uma rolagem e um dano (a concentração testa por dardo)."]}} };
})();
__m["src/jogo/regras/magias/defs/inflict-wounds.json"] = (function () {
return { default: {"magia":{"id":"inflict-wounds","nome":"Infligir Ferimentos","nivel":1,"escola":"necromancia","custo":{"acao":1,"espaco":1},"mira":{"tipo":"alvos","n":1,"alcance_m":1.5},"rolagem":{"tipo":"ataque","alcance":"corpo_a_corpo"},"params":{"dano":"3d10"},"porNivel":{"2":{"dano":"4d10"},"3":{"dano":"5d10"},"4":{"dano":"6d10"},"5":{"dano":"7d10"},"6":{"dano":"8d10"},"7":{"dano":"9d10"},"8":{"dano":"10d10"},"9":{"dano":"11d10"}},"efeitos":[{"quando":"acerto","faz":"dano","dados":"$dano","tipo":"necrotico"}],"notas":["PHB: ataque de magia corpo a corpo; 3d10 necrótico; +1d10 por espaço acima do 1º.","BG3: Target_InflictWounds, os mesmos números."]}} };
})();
__m["src/jogo/regras/magias/defs/shatter.json"] = (function () {
return { default: {"magia":{"id":"shatter","nome":"Despedaçar","nivel":2,"escola":"evocacao","custo":{"acao":1,"espaco":2},"mira":{"tipo":"area","alcance_m":18,"raio_m":3,"forma":"esfera"},"rolagem":{"tipo":"tr","atributo":"con","desvantagem_se":{"teste":"alvo_tem_tag","tag":"inorganico"}},"params":{"dano":"3d8"},"porNivel":{"3":{"dano":"4d8"},"4":{"dano":"5d8"},"5":{"dano":"6d8"},"6":{"dano":"7d8"},"7":{"dano":"8d8"},"8":{"dano":"9d8"},"9":{"dano":"10d8"}},"efeitos":[{"quando":"falha","faz":"dano","dados":"$dano","tipo":"trovao","rolagem":"estrondo"},{"quando":"sucesso","faz":"dano","dados":"$dano","tipo":"trovao","metade":true,"rolagem":"estrondo"}],"notas":["PHB: esfera de 10 ft a 60 ft, TR de CON, 3d8 de trovão, metade no sucesso; a criatura de material inorgânico (pedra, cristal, metal) tem desvantagem; +1d8 por espaço acima do 2º.","BG3: Target_Shatter, os mesmos números.","A desvantagem lê a tag `inorganico` da ficha."]}} };
})();
__m["src/jogo/regras/magias/defs/arms-of-hadar.json"] = (function () {
return { default: {"magia":{"id":"arms-of-hadar","nome":"Braços de Hadar","nivel":1,"escola":"conjuracao","custo":{"acao":1,"espaco":1},"mira":{"tipo":"area","raio_m":3,"forma":"esfera","quem":"em_volta"},"rolagem":{"tipo":"tr","atributo":"for"},"params":{"dano":"2d6"},"porNivel":{"2":{"dano":"3d6"},"3":{"dano":"4d6"},"4":{"dano":"5d6"},"5":{"dano":"6d6"},"6":{"dano":"7d6"},"7":{"dano":"8d6"},"8":{"dano":"9d6"},"9":{"dano":"10d6"}},"efeitos":[{"quando":"falha","faz":"dano","dados":"$dano","tipo":"necrotico","rolagem":"tentaculos"},{"quando":"falha","faz":"status","id":"sem_reacao","turnos":1},{"quando":"sucesso","faz":"dano","dados":"$dano","tipo":"necrotico","metade":true,"rolagem":"tentaculos"}],"notas":["PHB: cada criatura a 10 ft de você, TR de FOR; na falha, 2d6 necrótico e não pode reagir até a vez dela; metade no sucesso; +1d6 por espaço acima do 1º.","BG3: Shout_ArmsOfHadar, os mesmos números.","O \"sem reação\" é o status `sem_reacao` (o motor e a mesa leem para tirar a reação)."]},"status":[{"id":"sem_reacao","nome":"Sem reação","tom":"ruim","remove_quando":["inicio_da_vez_do_alvo"]}]} };
})();
__m["src/jogo/regras/magias/defs/cure-wounds.json"] = (function () {
return { default: {"magia":{"id":"cure-wounds","nome":"Curar Ferimentos","nivel":1,"escola":"evocacao","custo":{"acao":1,"espaco":1},"mira":{"tipo":"alvos","n":1,"alcance_m":1.5,"quem":"aliados"},"params":{"cura":"1d8"},"porNivel":{"2":{"cura":"2d8"},"3":{"cura":"3d8"},"4":{"cura":"4d8"},"5":{"cura":"5d8"},"6":{"cura":"6d8"},"7":{"cura":"7d8"},"8":{"cura":"8d8"},"9":{"cura":"9d8"}},"efeitos":[{"quando":"sempre","faz":"cura","dados":"$cura","soma_mod":true,"exceto_tags":["morto-vivo","constructo"]}],"notas":["PHB: toque; 1d8 + o mod. de conjuração; sem efeito em morto-vivo e constructo; +1d8 por espaço acima do 1º.","BG3: Target_CureWounds, os mesmos números."]}} };
})();
__m["src/jogo/regras/magias/defs/healing-word.json"] = (function () {
return { default: {"magia":{"id":"healing-word","nome":"Palavra Curativa","nivel":1,"escola":"evocacao","custo":{"bonus":1,"espaco":1},"mira":{"tipo":"alvos","n":1,"alcance_m":18,"quem":"aliados"},"params":{"cura":"1d4"},"porNivel":{"2":{"cura":"2d4"},"3":{"cura":"3d4"},"4":{"cura":"4d4"},"5":{"cura":"5d4"},"6":{"cura":"6d4"},"7":{"cura":"7d4"},"8":{"cura":"8d4"},"9":{"cura":"9d4"}},"efeitos":[{"quando":"sempre","faz":"cura","dados":"$cura","soma_mod":true,"exceto_tags":["morto-vivo","constructo"]}],"notas":["PHB: ação bônus, 60 ft; 1d4 + o mod. de conjuração; sem efeito em morto-vivo e constructo; +1d4 por espaço acima do 1º.","BG3: Target_HealingWord, os mesmos números."]}} };
})();
__m["src/jogo/regras/magias/defs/prayer-of-healing.json"] = (function () {
return { default: {"magia":{"id":"prayer-of-healing","nome":"Oração de Cura","nivel":2,"escola":"evocacao","custo":{"acao":1,"espaco":2},"mira":{"tipo":"alvos","n":6,"alcance_m":9,"quem":"aliados"},"params":{"cura":"2d8"},"porNivel":{"3":{"cura":"3d8"},"4":{"cura":"4d8"},"5":{"cura":"5d8"},"6":{"cura":"6d8"},"7":{"cura":"7d8"},"8":{"cura":"8d8"},"9":{"cura":"9d8"}},"efeitos":[{"quando":"sempre","faz":"cura","dados":"$cura","soma_mod":true,"exceto_tags":["morto-vivo","constructo"]}],"notas":["PHB: até 6 criaturas a 30 ft; 2d8 + o mod. de conjuração; 10 minutos de conjuração; +1d8 por espaço acima do 2º.","BG3 e Lafiga: 1 ação (o combate não tem conjuração de 10 min)."]}} };
})();
__m["src/jogo/regras/magias/defs/mass-healing-word.json"] = (function () {
return { default: {"magia":{"id":"mass-healing-word","nome":"Palavra Curativa em Massa","nivel":3,"escola":"evocacao","custo":{"bonus":1,"espaco":3},"mira":{"tipo":"alvos","n":6,"alcance_m":18,"quem":"aliados"},"params":{"cura":"1d4"},"porNivel":{"4":{"cura":"2d4"},"5":{"cura":"3d4"},"6":{"cura":"4d4"},"7":{"cura":"5d4"},"8":{"cura":"6d4"},"9":{"cura":"7d4"}},"efeitos":[{"quando":"sempre","faz":"cura","dados":"$cura","soma_mod":true,"exceto_tags":["morto-vivo","constructo"]}],"notas":["PHB: ação bônus, até 6 criaturas a 60 ft; 1d4 + o mod. de conjuração; +1d4 por espaço acima do 3º.","Um dado por alvo (o BG3 rola por alvo)."]}} };
})();
__m["src/jogo/regras/magias/defs/mass-cure-wounds.json"] = (function () {
return { default: {"magia":{"id":"mass-cure-wounds","nome":"Curar Ferimentos em Massa","nivel":5,"escola":"evocacao","custo":{"acao":1,"espaco":5},"mira":{"tipo":"alvos","n":6,"alcance_m":18,"quem":"aliados"},"params":{"cura":"3d8"},"porNivel":{"6":{"cura":"4d8"},"7":{"cura":"5d8"},"8":{"cura":"6d8"},"9":{"cura":"7d8"}},"efeitos":[{"quando":"sempre","faz":"cura","dados":"$cura","soma_mod":true,"exceto_tags":["morto-vivo","constructo"]}],"notas":["PHB: até 6 criaturas numa esfera de 30 ft a 60 ft; 3d8 + o mod. de conjuração; +1d8 por espaço acima do 5º.","A esfera: o núcleo recebe os alvos já escolhidos (a tela confere a esfera); um dado por alvo."]}} };
})();
__m["src/jogo/regras/magias/definicoes.ts"] = (function () {
/**
 * As DEFINIÇÕES de fábrica (doc 56, Fase 1 e os lotes A e B do §11): as 5 magias de prova e as dos lotes, em JSON (`defs/*.json`), registradas no registro
 * padrão. A magia nova entra aqui: o JSON em `defs/` e uma linha em `PACOTES` (o teste do esquema confere todas).
 */
const bless = __m["src/jogo/regras/magias/defs/bless.json"].default;
const fireball = __m["src/jogo/regras/magias/defs/fireball.json"].default;
const hex = __m["src/jogo/regras/magias/defs/hex.json"].default;
const shield = __m["src/jogo/regras/magias/defs/shield.json"].default;
const moonbeam = __m["src/jogo/regras/magias/defs/moonbeam.json"].default;
// Doc 56 §11, lotes A (status com bônus) e B (dano e cura por círculo).
const bane = __m["src/jogo/regras/magias/defs/bane.json"].default;
const shieldOfFaith = __m["src/jogo/regras/magias/defs/shield-of-faith.json"].default;
const mageArmor = __m["src/jogo/regras/magias/defs/mage-armor.json"].default;
const barkskin = __m["src/jogo/regras/magias/defs/barkskin.json"].default;
const blur = __m["src/jogo/regras/magias/defs/blur.json"].default;
const resistance = __m["src/jogo/regras/magias/defs/resistance.json"].default;
const bladeWard = __m["src/jogo/regras/magias/defs/blade-ward.json"].default;
const stoneskin = __m["src/jogo/regras/magias/defs/stoneskin.json"].default;
const magicMissile = __m["src/jogo/regras/magias/defs/magic-missile.json"].default;
const inflictWounds = __m["src/jogo/regras/magias/defs/inflict-wounds.json"].default;
const shatter = __m["src/jogo/regras/magias/defs/shatter.json"].default;
const armsOfHadar = __m["src/jogo/regras/magias/defs/arms-of-hadar.json"].default;
const cureWounds = __m["src/jogo/regras/magias/defs/cure-wounds.json"].default;
const healingWord = __m["src/jogo/regras/magias/defs/healing-word.json"].default;
const prayerOfHealing = __m["src/jogo/regras/magias/defs/prayer-of-healing.json"].default;
const massHealingWord = __m["src/jogo/regras/magias/defs/mass-healing-word.json"].default;
const massCureWounds = __m["src/jogo/regras/magias/defs/mass-cure-wounds.json"].default;
const { criaRegistro, registraPacote } = __m["src/jogo/regras/magias/executor.ts"];
                                               

const PACOTES                           = [bless, fireball, hex, shield, moonbeam,
  bane, shieldOfFaith, mageArmor, barkskin, blur, resistance, bladeWard, stoneskin, magicMissile, inflictWounds, shatter, armsOfHadar, cureWounds, healingWord, prayerOfHealing, massHealingWord, massCureWounds,
]                              ;
/** Os ids (apiIndex) que o núcleo resolve hoje: a bandeira do cliente e o servidor só mandam estes. */
const MAGIAS_DO_NUCLEO                    = PACOTES.map(p => p.magia.id);

let padrao                  = null;
/** O registro com as definições de fábrica (montado uma vez; o JSON inválido quebra aqui, com a lista dos erros). */
function registroPadrao()           {
  if (!padrao) {
    const reg = criaRegistro();
    for (const p of PACOTES) registraPacote(reg, p);
    padrao = reg;
  }
  return padrao;
}
return { PACOTES, MAGIAS_DO_NUCLEO, registroPadrao };
})();
__m["src/jogo/regras/magias/index.ts"] = (function () {
/**
 * O NÚCLEO DAS REGRAS DE MAGIA (doc 56): a porta única. `conjurar(entrada, rolar?)` → `{ eventos, estadoNovo, dados? }`.
 *
 * - Com `rolar`, os dados saem dele (o jogo passa o `rolaNoCombate`, que já rola pela semente do encontro).
 * - Sem `rolar`, saem de `entrada.dados`: a semente do servidor + o contador (`dadoDaSemente`, o mesmo do doc 28 MW5) ou
 *   uma fila fixa; a saída diz quantos saíram (`dados.usados`), para o servidor avançar o contador do encontro.
 *
 * O servidor roda ESTE arquivo empacotado (`api/vendor/regras/regras-magias.js`, pelo mini_racer) e chama a
 * `PORTA_DO_SERVIDOR` (JSON → JSON). Este arquivo é a entrada do empacotador: só imports relativos.
 */
const { executa } = __m["src/jogo/regras/magias/executor.ts"];
const { registroPadrao, MAGIAS_DO_NUCLEO } = __m["src/jogo/regras/magias/definicoes.ts"];
const { roladorDaEntrada } = __m["src/jogo/regras/magias/dados.ts"];
                                         

                                                                                   
/** A versão do contrato de entrada e saída (sobe quando um campo muda de sentido). */
const VERSAO_DO_NUCLEO = 1;

function conjurar(entrada         , rolar          , reg           = registroPadrao())                {
  if (rolar) return executa(entrada, rolar, reg);
  if (!entrada.dados) {
    const fichas = [entrada.conjurador, ...(entrada.alvos ?? []), ...(entrada.cena ?? [])].filter(Boolean);
    return { eventos: [{ tipo: 'recusa', motivo: 'sem dados: o servidor injeta o rolar ou a semente' }], estadoNovo: { fichas } };
  }
  const r = roladorDaEntrada(entrada.dados);
  const saida = executa(entrada, r.rolar, reg);
  return { ...saida, dados: { inicio: r.inicio, usados: r.usados() } };
}

/** JSON → JSON, sem exceção para fora: o erro de código vira `{ eventos: [recusa], erro }` (o servidor loga o `erro`). */
function conjurarJson(texto        )         {
  try {
    return JSON.stringify(conjurar(JSON.parse(texto)           ));
  } catch (e) {
    const mensagem = e instanceof Error ? e.message : String(e);
    return JSON.stringify({ eventos: [{ tipo: 'recusa', motivo: 'erro interno das regras' }], erro: mensagem });
  }
}

/** O que o `vendor/regras/regras-magias.js` expõe como `RegrasMagias` (o mini_racer só troca texto). */
const PORTA_DO_SERVIDOR = {
  conjurar: conjurarJson,
  magias: ()         => JSON.stringify(MAGIAS_DO_NUCLEO),
  versao: ()         => VERSAO_DO_NUCLEO,
};
return { VERSAO_DO_NUCLEO, conjurar, conjurarJson, PORTA_DO_SERVIDOR };
})();
return __m["src/jogo/regras/magias/index.ts"].PORTA_DO_SERVIDOR;
})();
if (typeof globalThis !== "undefined") globalThis.RegrasMagias = RegrasMagias;
