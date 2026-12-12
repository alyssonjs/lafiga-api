# frozen_string_literal: true

module Sobreviventes
  # Recebe lotes pequenos do cliente e medidas da regra. Nenhum campo de identidade do cliente entra na tabela.
  module Telemetria
    module_function

    class Recusa < StandardError; end

    DO_SERVIDOR = %w[tut_gelada tut_morte tut_volta tut_manha].freeze
    CAUSAS_DO_SERVIDOR = %w[frio sede frio_no_descanso].freeze
    CAMPOS = %w[dur_s dicas_vistas como nivel causa natural total cd mensagem momento opcao acao onde faixa
                exaustao_depois exaustao ultimo_evento vivo exaustao agua_ml comida_g descansou horas_geladas
                minutos_ate_fogo].freeze

    def grava!(sobrevivente, eventos, agora: Time.current)
      raise Recusa, 'envie de 1 a 50 eventos' unless eventos.is_a?(Array) && eventos.size.between?(1, 50)

      minuto = sobrevivente.vila.mundo.minuto_em(agora)
      linhas = eventos.map { |evento| monta(sobrevivente, evento, minuto: minuto, agora: agora, cliente: true) }
      VilaTelemetria.transaction { linhas.each(&:save!) }
      linhas.size
    end

    # Telemetria nunca interfere na virada, na morte ou na volta.
    def grava_do_servidor!(sobrevivente, evento, dados = {})
      minuto = dados['minuto'] || dados[:minuto] || sobrevivente.vila.mundo.minuto_em(Time.current)
      progresso = Tutorial.para_api(sobrevivente)
      return if progresso['modo'] == 'pulado' ||
        (progresso['fechado_minuto'] && minuto - progresso['fechado_minuto'] > Mundo::Relogio::MINUTOS_NO_DIA)
      return unless DO_SERVIDOR.include?(evento) || (evento == 'tut_falha' && CAUSAS_DO_SERVIDOR.include?(dados['causa'] || dados[:causa]))

      carga = dados.stringify_keys.except('minuto', 'passo')
      linha = monta(sobrevivente, { 'evento' => evento, 'passo' => dados['passo'] || dados[:passo],
                                   'minuto' => minuto, 'dados' => carga }, minuto: minuto, agora: Time.current, cliente: false)
      VilaTelemetria.transaction(requires_new: true) { linha.save! }
      linha
    rescue StandardError => e
      Rails.logger.warn("[telemetria] #{e.class}: #{e.message}")
      nil
    end

    # Só a primeira rolagem bem-sucedida numa fogueira de um mapa da vila conta.
    def minutos_ate_fogo(sobrevivente)
      chegada = Tutorial.para_api(sobrevivente)['chegada_ms']
      return nil unless chegada

      mapas = sobrevivente.vila.mapas_em_blocos.pluck(:id)
      return nil if mapas.empty?

      primeira = Dados::Rolagem.where('created_at >= ?', Mundo::Relogio.hora_em_ms(chegada))
                               .where('chave LIKE ?', 'acender:mapa-%').order(:created_at).find do |r|
        mapas.any? { |id| r.chave.start_with?("acender:mapa-#{id}:") } && r.detalhe['sucesso'] == true
      end
      primeira && (Mundo::Relogio.ms(primeira.created_at) - chegada).div(60_000)
    rescue StandardError => e
      Rails.logger.warn("[telemetria] minutos_ate_fogo: #{e.class}: #{e.message}")
      nil
    end

    def monta(sobrevivente, entrada, minuto:, agora:, cliente:)
      raise Recusa, 'evento inválido' unless entrada.is_a?(Hash)

      e = entrada.stringify_keys
      nome = e['evento']
      raise Recusa, 'evento fora da lista' unless VilaTelemetria::EVENTOS.include?(nome)

      dados = e['dados'] || {}
      raise Recusa, 'dados inválidos' unless dados.is_a?(Hash)

      dados = dados.stringify_keys
      if cliente && (DO_SERVIDOR.include?(nome) || (nome == 'tut_falha' && CAUSAS_DO_SERVIDOR.include?(dados['causa'])))
        raise Recusa, 'esse evento é gravado pelo servidor'
      end
      raise Recusa, 'campo inválido nos dados' if (dados.keys - CAMPOS).any?
      raise Recusa, 'dados devem ter até 2 KB' if dados.to_json.bytesize > 2048
      dados['mensagem'] = dados['mensagem'].to_s.first(120) if nome == 'tut_recusa' && dados.key?('mensagem')
      raise Recusa, 'dados devem conter só números, estados e texto curto' unless dados.values.all? do |valor|
        valor.nil? || valor == true || valor == false || valor.is_a?(Numeric) ||
          (valor.is_a?(String) && valor.length <= 120)
      end

      passo = e['passo']
      raise Recusa, 'passo inválido' unless passo.nil? || (passo.is_a?(String) && passo.length <= 60)
      medido = e.fetch('minuto', minuto)
      raise Recusa, 'minuto inválido' unless medido.is_a?(Integer) && medido >= 0 && medido <= minuto

      chegada = Tutorial.para_api(sobrevivente)['chegada_ms'] || Mundo::Relogio.ms(sobrevivente.created_at)
      online = sobrevivente.vila.sobreviventes.where(batimento_em: (agora - Necessidades::ONLINE_S.seconds)..agora).count
      VilaTelemetria.new(vila: sobrevivente.vila, sobrevivente: sobrevivente, evento: nome, passo: passo,
                         minuto: medido, t_real_s: [(Mundo::Relogio.ms(agora) - chegada).div(1000), 0].max,
                         online: online, modo: Tutorial.para_api(sobrevivente)['modo'], dados: dados, criado_em: agora)
    end
  end
end
