# frozen_string_literal: true

module Servidores
  # OS BICHOS AO VIVO (doc 28, MW3): o servidor é a fonte dos bichos (a matilha, a onda, a prova e a caça andam no
  # `relogio`, a cada `ProcessoRelogio::TIQUE`). Depois de cada pista rápida, cada mapa de servidor com gente online
  # publica o evento `bichos` com a lista compacta (id, espécie, célula, virada, estado), só quando ela mudou desde o
  # último (a impressão no `Eventos::Armazem`). O bloco segue chegando pelo `bloco_mudou`; o evento é o passo do relógio
  # que todas as telas recebem ao mesmo tempo, e o snapshot leva a mesma lista para quem entra ou pulou uma versão.
  module Bichos
    VALIDADE_S = 600
    LIMITE = 120

    module_function

    def do_mapa(mapa)
      mapa.mapa_blocos.where('objetos @> ?::jsonb', [{ tipo: MapaBloco::BICHO }].to_json).order(:id).flat_map do |b|
        b.objetos.select { |o| o['tipo'] == MapaBloco::BICHO }.map do |o|
          { id: o['id'], especie: o['especie'], col: o['col'], lin: o['lin'], virado: o['virado'], estado: o['estado'],
            bc: b.bc, bl: b.bl }
        end
      end.first(LIMITE)
    end

    # os mapas de servidor com gente online agora (o batimento da `Saude`)
    def mapas_online(agora:)
      ids = Sobrevivente.where(batimento_em: (agora - Sobreviventes::Saude::JANELA_ONLINE_S.seconds)..agora)
                        .pluck(Arel.sql("(posicao ->> 'battle_map_id')::integer")).compact.uniq
      BattleMap.where(id: ids, armazenamento: 'blocos').where.not(servidor_id: nil)
    end

    # publica o `bichos` de cada mapa online cuja lista mudou; devolve quantos saíram
    def publica_online!(agora:)
      mapas_online(agora: agora).sum { |mapa| publica!(mapa) ? 1 : 0 }
    end

    def publica!(mapa)
      return false unless mapa.servidor_id

      lista = do_mapa(mapa)
      impressao = Digest::SHA1.hexdigest(lista.to_json)
      chave = "servidor_eventos/bichos/#{mapa.id}"
      return false if Eventos::Armazem.get(chave) == impressao

      Eventos::Armazem.set(chave, impressao, ex: VALIDADE_S)
      Eventos.publica(mapa.servidor_id, 'bichos', { battle_map_id: mapa.id, bichos: lista,
                                                    passo_ms: ProcessoRelogio::TIQUE * 1000 })
      true
    rescue ArgumentError => e
      Rails.logger.warn("[MW3] bichos do mapa #{mapa.id} não publicados: #{e.message}")
      false
    end

    # o estado do snapshot: os bichos de cada mapa do servidor com gente online
    def estado_do_servidor(servidor_id, agora: Time.current)
      mapas_online(agora: agora).where(servidor_id: servidor_id).to_h { |m| [m.id.to_s, do_mapa(m)] }
    end
  end
end
