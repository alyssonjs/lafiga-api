# frozen_string_literal: true

class Mundo
  module Agenda
    # O CLIMA da vila (L1.13; `sobrevivencia.md` §4.11 e §4.13): a chuva (`nenhuma`, `fraca`, `forte`) e o vento forte,
    # do minuto do evento até `duracao_min` depois (sem duração, até o próximo). A chuva forte apaga as fogueiras sem
    # coifa; a chuva molha quem está fora do abrigo; o fim da chuva deixa secando (`Sobreviventes::Acampamento.muda_o_clima!`).
    #
    # O CLIMA PELA SEMENTE (L1.9): a vila com `semente` tem o tempo do dia pela regra pura (`::Mundo::Clima`), com os
    # 10d100 da fonte `hmac` numa chave da semente e do dia (`dados_do_dia`: a mesma semente dá o mesmo clima, em
    # qualquer vila). `garante!` marca os episódios do dia de agora (os que ainda não acabaram) e os do dia seguinte, um
    # evento por episódio, idempotente pela chave; a virada do dia (4h) o chama, então o dia de amanhã está sempre
    # marcado. A rota de dev (`POST …/acampamento/clima`) continua marcando por cima, com a origem `dev`: o clima que
    # vale é o último que começou, e o fim de um episódio que outro já trocou não faz nada (`encerra`).
    #
    # `dados`: `vila_id`, `chuva`, `vento_forte`, `duracao_min` e, no evento do FIM, `encerra` (o `desde` do clima que ele
    # encerra: se outro clima já o trocou, o fim não faz nada; o `ate` também tem de ser o minuto do fim, `encerra?`).
    module Clima
      module_function

      TIPO = 'clima'

      def chave(vila_id, minuto, origem)
        "#{TIPO}:vila-#{vila_id}:min-#{minuto}:#{origem}"
      end

      def marca(mundo, vila, minuto:, chuva:, vento_forte: false, duracao_min: nil, origem: 'agenda')
        unless Sobreviventes::Termica::CHUVAS.include?(chuva.to_s)
          raise ArgumentError, "chuva desconhecida: #{chuva.inspect} (#{Sobreviventes::Termica::CHUVAS.join(', ')})"
        end
        raise ArgumentError, "duração inválida: #{duracao_min.inspect}" unless duracao_min.nil? || (duracao_min.is_a?(Integer) && duracao_min.positive?)

        Marca.call(mundo, minuto: minuto, tipo: TIPO, chave: chave(vila.id, minuto, origem),
                          dados: { 'vila_id' => vila.id, 'chuva' => chuva.to_s, 'vento_forte' => vento_forte == true,
                                   'duracao_min' => duracao_min })
      end

      # ───────── o clima pela semente (L1.9) ─────────

      ORIGEM = 'semente'

      def chave_dos_dados(semente, dia)
        "#{TIPO}:semente-#{semente}:v#{::Mundo::Clima::VERSAO}:dia-#{dia}"
      end

      # os 10d100 do dia do clima: um rolo por semente, versão e dia (sem a vila: a mesma semente, os mesmos dados)
      def dados_do_dia(semente, dia, contexto: {})
        rolagem = Dados::Rola.call(expressao: ::Mundo::Clima::EXPRESSAO, chave: chave_dos_dados(semente, dia), fonte: :hmac,
                                   contexto: contexto.merge('causa' => 'clima', 'semente' => semente, 'dia' => dia))
        rolagem.dados.flat_map { |g| g['rolagens'] }
      end

      # o clima do dia pela regra (a estação do dia das 4h; a primeira noite no dia da chegada)
      def do_dia(mundo, vila, dia)
        e = ::Mundo::Estacao.estado(::Mundo::Clima.janela(dia)['inicio'])
        ::Mundo::Clima.do_dia(
          dia: dia, estacao: { 'de' => e[:de].to_s, 'para' => e[:para].to_s, 'passo_da_ponte' => e[:passo_da_ponte] },
          dados: dados_do_dia(vila.semente, dia, contexto: { 'mundo_id' => mundo.id, 'vila_id' => vila.id }),
          primeira_noite: !vila.dia_da_chegada.nil? && dia == vila.dia_da_chegada,
        )
      end

      # Marca os episódios do dia que ainda não acabaram em `desde` (o que está em curso entra com o início no passado:
      # o próximo `Avanca` o aplica). O que começou antes do minuto 0 (o dia −1 no início do mundo) entra no 0, com o
      # mesmo fim; o que acaba até o 0 não entra. → o clima do dia
      def marca_o_dia!(mundo, vila, dia, desde: nil)
        clima = do_dia(mundo, vila, dia)
        clima['episodios'].each do |ep|
          next if (desde && ep['fim'] <= desde) || ep['fim'] <= 0

          inicio = [ep['inicio'], 0].max
          marca(mundo, vila, minuto: inicio, chuva: ep['chuva'], vento_forte: ep['vento_forte'],
                             duracao_min: ep['fim'] - inicio, origem: "#{ORIGEM}-dia-#{dia}")
        end
        clima
      end

      # O dia de agora e o seguinte na agenda; a primeira vez grava o dia da primeira noite (`dia_da_chegada`). Sem
      # semente, nada. → [hoje, amanhã]
      #
      # A chegada se grava pelo banco, só se ainda for nula: duas chamadas ao mesmo tempo (a virada e o GET, com a vila
      # lida antes de a outra gravar) gravam uma vez só, e a que perde relê a vila com o dia da outra.
      def garante!(mundo, vila, minuto)
        return nil if vila.semente.nil?

        dia = ::Mundo::Clima.dia_do_clima(minuto)
        if vila.dia_da_chegada.nil?
          Vila.where(id: vila.id, dia_da_chegada: nil).update_all(dia_da_chegada: ::Mundo::Clima.dia_da_chegada(minuto))
          vila.reload
        end
        [marca_o_dia!(mundo, vila, dia, desde: minuto), marca_o_dia!(mundo, vila, dia + 1)]
      end

      # O que o GET do clima lê: o que vale agora (o `vilas.clima`, com o de dev por cima), o que isso faz nas tarefas, o
      # próximo episódio e os dois dias pela regra.
      def previsao(mundo, vila, minuto)
        dias = vila.semente.nil? ? [] : [0, 1].map { |n| do_dia(mundo, vila, ::Mundo::Clima.dia_do_clima(minuto) + n) }
        chuva = Sobreviventes::Termica.chuva(vila.clima, minuto)
        vento = Sobreviventes::Termica.vento_forte?(vila.clima, minuto)
        vigente = Sobreviventes::Termica.vigente?(vila.clima, minuto)
        {
          'minuto' => minuto, 'semente' => vila.semente, 'versao' => ::Mundo::Clima::VERSAO, 'dia' => ::Mundo::Clima.dia_do_clima(minuto),
          'dia_da_chegada' => vila.dia_da_chegada,
          'atual' => { 'chuva' => chuva, 'vento_forte' => vento, 'tipo' => ::Mundo::Clima.tipo(chuva, vento),
                       'desde' => vigente ? vila.clima['desde'] : nil, 'ate' => vigente ? vila.clima['ate'] : nil },
          'tarefas' => ::Mundo::Clima.para_as_tarefas(chuva: chuva, vento_forte: vento),
          'proximo' => ::Mundo::Clima.proximo(dias.flat_map { |d| d['episodios'] }, minuto),
          'dias' => dias,
        }
      end

      def call(evento, _momento)
        d = evento.dados
        vila = Vila.find_by(id: d['vila_id'])
        return { 'vila_id' => d['vila_id'], 'ignorado' => true } unless vila
        if d.key?('encerra') && !encerra?(vila.clima, d['encerra'], evento.minuto)
          return { 'vila_id' => vila.id, 'ignorado' => 'outro clima' }
        end

        ate = d['duracao_min'] && (evento.minuto + d['duracao_min'])
        feito = Sobreviventes::Acampamento.muda_o_clima!(vila, minuto: evento.minuto, chuva: d['chuva'],
                                                               vento_forte: d['vento_forte'], ate: ate)
        if ate
          Marca.call(evento.mundo, minuto: ate, tipo: TIPO, chave: chave(vila.id, ate, "fim-de-#{evento.minuto}"),
                                   dados: { 'vila_id' => vila.id, 'chuva' => Sobreviventes::Termica::SEM_CHUVA,
                                            'vento_forte' => false, 'duracao_min' => nil, 'encerra' => evento.minuto })
        end
        { 'vila_id' => vila.id }.merge(feito)
      end

      # O fim encerra o clima que ele marcou: o que começou em `desde` e acaba no minuto do fim. Outro que começou no
      # mesmo minuto (o de dev, sem fim ou com outro) não é dele.
      def encerra?(clima, desde, minuto)
        clima['desde'] == desde && clima['ate'] == minuto
      end
    end
  end
end
