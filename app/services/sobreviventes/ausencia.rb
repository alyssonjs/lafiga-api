# frozen_string_literal: true

module Sobreviventes
  # Os fatos da volta vêm apenas do que o servidor já registrou durante a ausência.
  module Ausencia
    module_function

    def para_api(sobrevivente, agora: Time.current)
      falta = sobrevivente.ultima_ausencia
      return nil unless falta.is_a?(Hash) && falta['desde_ms'] && falta['ate_ms']

      vila = sobrevivente.vila
      mundo = vila.mundo
      desde = Mundo::Relogio.hora_em_ms(falta['desde_ms'])
      ate = Mundo::Relogio.hora_em_ms(falta['ate_ms'])
      desde_min = mundo.minuto_em(desde)
      ate_min = mundo.minuto_em(ate)
      viradas = mundo.eventos.where(tipo: 'virada_do_dia', minuto: desde_min..ate_min)
                     .where("dados ->> 'vila_id' = ?", vila.id.to_s).where.not(processado_em: nil)
      mapas = vila.mapas_em_blocos.pluck(:id)
      fatos = fatos_do_fogo(mundo, mapas, desde, ate) + fatos_do_grupo(vila, mundo, sobrevivente, desde, ate) +
              fatos_da_matilha(mundo, mapas, sobrevivente, desde, ate) + fatos_do_clima(vila, mundo, desde_min, ate_min)
      fatos = fatos.sort_by { |f| -f.delete(:ordem) }.first(30)
      fogo = Manha.fogueira(sobrevivente, mundo, mundo.minuto_em(agora)...mundo.minuto_em(agora) + 1,
                           mundo.minuto_em(agora))
      { desde_dia: desde_min.div(Mundo::Relogio::MINUTOS_NO_DIA),
        ate_dia: ate_min.div(Mundo::Relogio::MINUTOS_NO_DIA), vista: falta['vista'] == true,
        abre: viradas.exists? && falta['vista'] != true, fatos: fatos,
        voce: { pv: sobrevivente.pv, pv_max: sobrevivente.pv_max, exaustao: sobrevivente.exaustao },
        hoje: Manha.hoje(sobrevivente), fogo_min: fogo && fogo[:durou] ? fogo[:sobra_min] : nil }
    end

    def fatos_do_fogo(mundo, mapas, desde, ate)
      return [] if mapas.empty?

      mundo.eventos.where(tipo: 'fogueira_apaga', processado_em: desde..ate).order(processado_em: :desc).limit(100)
           .filter_map do |e|
        next unless mapas.include?(e.dados['battle_map_id']) && e.resultado&.dig('fim') == 'apagou'

        fato("fogo-#{e.id}", e.minuto, 'fogo', "A fogueira apagou #{hora(e.minuto)}.", e.processado_em)
      end
    end

    def fatos_do_grupo(vila, mundo, sobrevivente, desde, ate)
      chegadas = vila.sobreviventes.where(created_at: desde..ate).where.not(id: sobrevivente.id).map do |s|
        minuto = mundo.minuto_em(s.created_at)
        fato("grupo-chegou-#{s.id}", minuto, 'grupo', "#{s.nome} chegou à vila.", s.created_at)
      end
      voltas = mundo.eventos.where(tipo: 'retorno', processado_em: desde..ate).where.not(resultado: nil)
      voltas.filter_map do |e|
        s = vila.sobreviventes.find_by(id: e.dados['sobrevivente_id'])
        next unless s && s.id != sobrevivente.id && !e.resultado['ignorado']

        [fato("grupo-morreu-#{e.id}", e.dados['morto_em'], 'grupo', "#{s.nome} morreu.", e.processado_em),
         fato("grupo-voltou-#{e.id}", e.minuto, 'grupo', "#{s.nome} voltou.", e.processado_em)]
      end.flatten + chegadas
    end

    def fatos_da_matilha(_mundo, mapas, sobrevivente, desde, ate)
      return [] if mapas.empty?

      rolagens = Dados::Rolagem.where(created_at: desde..ate).where('chave LIKE ?', 'matilha:%').order(:created_at)
      grupos = rolagens.select do |r|
        mapas.any? { |id| r.chave.start_with?("matilha:#{id}:") } &&
          r.contexto['sobrevivente_id'] != sobrevivente.id && r.detalhe['sucesso'] == true
      end.group_by { |r| Sobreviventes::Matilha.noite_de(r.contexto['minuto'].to_i) }
      grupos.map do |dia, lista|
        n = lista.size
        fato("ameaca-#{dia}", lista.last.contexto['minuto'].to_i, 'ameaca',
             "Os lobos morderam #{n} #{n == 1 ? 'vez' : 'vezes'} na noite do dia #{dia}.", lista.last.created_at)
      end
    end

    def fatos_do_clima(vila, mundo, desde_min, ate_min)
      return [] unless vila.semente

      primeiro = Mundo::Clima.dia_do_clima(desde_min)
      ultimo = Mundo::Clima.dia_do_clima(ate_min)
      (([primeiro, ultimo - 29].max)..ultimo).flat_map do |dia|
        Mundo::Agenda::Clima.do_dia(mundo, vila, dia)['episodios'].filter_map do |ep|
          next if ep['chuva'] == 'nenhuma' || ep['fim'] < desde_min || ep['inicio'] > ate_min

          fato("clima-#{dia}-#{ep['inicio']}", ep['inicio'], 'clima',
               "Choveu #{hora(ep['inicio'])} #{hora(ep['fim'], ate: true)}.",
               Mundo::Relogio.hora_em_ms(falta_ms_do_minuto(mundo, ep['inicio'])))
        end
      end
    end

    def falta_ms_do_minuto(mundo, minuto)
      Mundo::Relogio.ms(mundo.epoca_em) + (minuto - mundo.minuto_na_epoca) * 60_000 / mundo.fator
    end

    def fato(id, minuto, tipo, texto, tempo)
      { id: id, dia: minuto.div(Mundo::Relogio::MINUTOS_NO_DIA), tipo: tipo, texto: texto,
        ordem: Mundo::Relogio.ms(tempo) }
    end

    def hora(minuto, ate: false)
      "#{ate ? 'até' : 'às'} #{minuto.divmod(Mundo::Relogio::MINUTOS_NO_DIA).last.div(60)}h"
    end
  end
end
