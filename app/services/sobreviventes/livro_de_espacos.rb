# frozen_string_literal: true

module Sobreviventes
  # O LIVRO DE ESPAÇOS do sobrevivente (doc 52 C6.2a): o livro ÚNICO, no servidor, de todas as magias do jogo (a da caça e a do
  # combate). O jogo do mundo é independente (DD-138): a ficha da mesa só dá o TETO (`SpellRules.standard_slot_table` e o pacto);
  # o que o sobrevivente já gastou mora em `tutorial['magias']['gastos']` (o mesmo jsonb da caça, sem migration):
  #   { '1' => n, ..., '9' => n, 'pact' => n }
  # O descanso longo apaga o livro e os recibos (`MagiaDaCaca.recarga_do_descanso!`); o descanso curto zera só o `pact`.
  module LivroDeEspacos
    module_function

    Recusa = Caca::Recusa
    PACTO = 'pact'
    MARCA_ARCANA = 'recuperacao_arcana'
    # LJ, Recuperação Arcana: nenhum espaço de 6º círculo ou mais
    CIRCULO_MAXIMO_DA_RECUPERACAO = 5
    MAXIMO_DE_RECIBOS = 20
    TAMANHO_DA_CHAVE = 64

    # os totais: pela ficha, ou (sem ficha) pela tabela da classe do sobrevivente (`Classe.espacos`, `config/mundo/classes.json`):
    # { '1' => n, ..., 'pact' => n, 'pact_circulo' => c } (só o que passa de 0)
    def totais(sobrevivente, sheet)
      base = totais_da_ficha(sobrevivente, sheet)
      # a Fonte de Magia (criar): espaços ALÉM do total, até o descanso longo (`extras`)
      extras(sobrevivente).each { |c, n| base[c] = base[c].to_i + n.to_i if base[c].to_i.positive? && n.to_i.positive? }
      base
    end

    def totais_da_ficha(sobrevivente, sheet)
      return Classe.espacos(sobrevivente).dup unless sheet

      t = SpellRules.standard_slot_table(sheet).each_with_object({}) { |(c, n), h| h[c.to_s] = n.to_i if n.to_i.positive? }
      pacto = SpellRules.pact_magic(sheet)
      t.merge!(PACTO => pacto[:slots].to_i, 'pact_circulo' => pacto[:level].to_i) if pacto[:slots].to_i.positive?
      t
    end

    # → { espacos: [{ circulo:, total:, gastos: }], pacto: { circulo:, total:, gastos: } | nil, recuperacao_arcana_usada: bool }
    def estado(sobrevivente, sheet)
      t = totais(sobrevivente, sheet)
      g = gastos(sobrevivente)
      espacos = t.keys.grep(/\A\d\z/).sort_by(&:to_i).map { |c| { circulo: c.to_i, total: t[c], gastos: [g[c].to_i, t[c]].min } }
      pacto = t.key?(PACTO) ? { circulo: t['pact_circulo'], total: t[PACTO], gastos: [g[PACTO].to_i, t[PACTO]].min } : nil
      { espacos: espacos, pacto: pacto, recuperacao_arcana_usada: magias(sobrevivente)[MARCA_ARCANA] == true }
    end

    # gasta 1 espaço (ou 1 do pacto); recusa sem total ou sem espaço sobrando. → o `estado`. Com a `chave` (do cliente, até 64
    # caracteres) o gasto deixa um RECIBO (`recibos`, os 20 mais recentes): a mesma chave de novo não gasta outra vez.
    def gasta!(sobrevivente, sheet:, circulo:, pacto: false, chave: nil)
      circulo = inteiro!(circulo)
      chave = chave_valida!(chave)
      sobrevivente.with_lock do
        unless (chave && recibos(sobrevivente).key?(chave)) || sem_gastar?(sobrevivente)
          casa = confere!(sobrevivente, sheet, circulo, pacto: pacto)
          mudancas = { 'gastos' => gastos(sobrevivente).merge(casa => gastos(sobrevivente)[casa].to_i + 1) }
          mudancas['recibos'] = com_recibo(recibos(sobrevivente), chave, casa) if chave
          grava!(sobrevivente, mudancas)
        end
      end
      estado(sobrevivente, sheet)
    end

    # a Fonte de Magia, criar (doc 52 C6.2c): gasta pontos e ganha 1 espaço do círculo. Se há espaço gasto desse círculo, ele volta
    # (baixa 1 de `gastos`); senão soma 1 em `extras` (um espaço além do total, como no 5e). A `chave` é o recibo: repetida, não cria
    # de novo. O descanso longo zera `extras`. → o `estado`.
    def cria!(sobrevivente, sheet:, circulo:, chave: nil)
      circulo = inteiro!(circulo)
      chave = chave_valida!(chave)
      sobrevivente.with_lock do
        unless chave && recibos(sobrevivente).key?(chave)
          c = circulo.to_s
          raise Recusa, "você não tem espaço de #{circulo}º círculo" unless totais_da_ficha(sobrevivente, sheet)[c].to_i.positive?

          g = gastos(sobrevivente)
          mudancas = if g[c].to_i.positive?
                       { 'gastos' => g.merge(c => g[c].to_i - 1).reject { |_, n| n.to_i.zero? } }
                     else
                       { 'extras' => extras(sobrevivente).merge(c => extras(sobrevivente)[c].to_i + 1) }
                     end
          mudancas['recibos'] = com_recibo(recibos(sobrevivente), chave, c, 'cria') if chave
          grava!(sobrevivente, mudancas)
        end
      end
      estado(sobrevivente, sheet)
    end

    # só a conferência (a conjura da caça gasta junto com o efeito): → a chave do livro ('1'..'9' ou 'pact')
    def confere!(sobrevivente, sheet, circulo, pacto: false)
      return pacto ? PACTO : circulo.to_s if sem_gastar?(sobrevivente)

      t = totais(sobrevivente, sheet)
      if pacto
        raise Recusa, 'você não tem espaço de pacto' unless t.key?(PACTO)
        raise Recusa, "o espaço de pacto é de #{t['pact_circulo']}º círculo" unless t['pact_circulo'] == circulo.to_i

        chave = PACTO
        total = t[PACTO]
        nome = 'pacto'
      else
        chave = circulo.to_s
        total = t[chave].to_i
        raise Recusa, "você não tem espaço de #{circulo}º círculo" if total.zero?

        nome = "#{circulo}º círculo"
      end
      raise Recusa, "sem espaço de #{nome}" if gastos(sobrevivente)[chave].to_i >= total

      chave
    end

    # o hash `gastos` com 1 gasto a mais no círculo (para o `grava!` da caça gravar junto com o efeito)
    def gastos_com_mais_um(sobrevivente, circulo)
      return gastos(sobrevivente) if sem_gastar?(sobrevivente)

      gastos(sobrevivente).merge(circulo.to_s => gastos(sobrevivente)[circulo.to_s].to_i + 1)
    end

    # devolve o espaço de um RECIBO (o cliente, quando a conjura dele falhou depois do gasto otimista) e apaga o recibo. Sem
    # recibo (nunca existiu, já devolvido, ou saiu do descanso longo / dos 20 mais recentes), recusa: só se devolve o que se gastou.
    def devolve!(sobrevivente, chave:)
      chave = chave_valida!(chave)
      sobrevivente.with_lock do
        recibo = recibos(sobrevivente)[chave]
        raise Recusa, 'esse gasto não existe' unless recibo.is_a?(Hash) && recibo['c'].present? && recibo['t'] != 'cria'

        g = gastos(sobrevivente)
        casa = recibo['c']
        grava!(sobrevivente, 'gastos' => g.merge(casa => [g[casa].to_i - 1, 0].max).reject { |_, n| n.to_i.zero? },
                             'recibos' => recibos(sobrevivente).except(chave).presence)
      end
    end

    # LJ, Recuperação Arcana (Mago): 1 vez por descanso longo; a soma dos círculos ≤ metade do nível de Mago (para cima); nenhum de
    # 6º+. Cada círculo pedido devolve 1 espaço gasto desse círculo. Limite conhecido: NÃO se confere que foi "depois de um
    # descanso curto" (o jogo não guarda o descanso curto como evento); fica por conta da mesa.
    def recuperacao_arcana!(sobrevivente, sheet:, circulos:)
      circulos = Array(circulos).map { |c| inteiro!(c) }
      sobrevivente.with_lock do
        raise Recusa, 'a Recuperação Arcana já foi usada neste descanso longo' if magias(sobrevivente)[MARCA_ARCANA] == true

        nivel = nivel_de_mago(sobrevivente, sheet)
        raise Recusa, 'só o Mago tem Recuperação Arcana' unless nivel.positive?
        raise Recusa, 'escolha ao menos 1 espaço' if circulos.empty?
        raise Recusa, 'nenhum espaço de 6º círculo ou mais' if circulos.any? { |c| c < 1 || c > CIRCULO_MAXIMO_DA_RECUPERACAO }

        teto = (nivel / 2.0).ceil
        raise Recusa, "a soma dos círculos passa de #{teto}" if circulos.sum > teto

        g = gastos(sobrevivente)
        circulos.tally.each do |c, qtd|
          raise Recusa, "não há #{qtd} espaço(s) gasto(s) de #{c}º círculo" if g[c.to_s].to_i < qtd

          g = g.merge(c.to_s => g[c.to_s].to_i - qtd)
        end
        grava!(sobrevivente, 'gastos' => g.reject { |_, n| n.to_i.zero? }, MARCA_ARCANA => true)
      end
      estado(sobrevivente, sheet)
    end

    # sobrou espaço de pacto gasto: o Bruxo descansa curto por ele mesmo, com o PV cheio ou sem dado de vida
    def pacto_a_recarregar?(sobrevivente)
      gastos(sobrevivente)[PACTO].to_i.positive?
    end

    # o descanso curto do jogo fechou: o pacto do Bruxo volta; o resto do livro fica
    def descanso_curto!(sobrevivente)
      sobrevivente.with_lock do
        g = gastos(sobrevivente)
        grava!(sobrevivente, 'gastos' => g.except(PACTO)) if g.key?(PACTO)
      end
    end

    # com ficha, o nível de Mago dela; sem ficha, o da classe do sobrevivente (só o Mago conta)
    def nivel_de_mago(sobrevivente, sheet)
      unless sheet
        return sobrevivente.classe == 'wizard' ? Classe.nivel(sobrevivente) : 0
      end

      sheet.sheet_klasses.includes(:klass).select { |sk| sk.klass&.api_index == 'wizard' }.sum { |sk| sk.level.to_i }
    end

    # os recibos dos gastos: { chave => { 'c' => '1'..'9' | 'pact', 'n' => ordem } }; o `n` só ordena (o jsonb não guarda a ordem)
    def recibos(sobrevivente)
      Hash(magias(sobrevivente)['recibos'])
    end

    def com_recibo(atuais, chave, casa, tipo = nil)
      n = atuais.values.map { |r| r['n'].to_i }.max.to_i + 1
      novos = atuais.merge(chave => { 'c' => casa, 'n' => n }.merge(tipo ? { 't' => tipo } : {}))
      novos.sort_by { |_, r| -r['n'].to_i }.first(MAXIMO_DE_RECIBOS).to_h
    end

    def chave_valida!(chave)
      return nil if chave.nil?

      chave = chave.to_s
      raise Recusa, "chave deve ter de 1 a #{TAMANHO_DA_CHAVE} caracteres" unless chave.length.between?(1, TAMANHO_DA_CHAVE)

      chave
    end

    # SÓ PARA TESTE, fora da produção (a mesa, 12/12): `tutorial['magias_sem_gastar'] = true` conjura qualquer círculo sem
    # gastar espaço (liga pelo `rails runner`; a produção ignora)
    def sem_gastar?(sobrevivente)
      !Rails.env.production? && (sobrevivente.tutorial || {})['magias_sem_gastar'] == true
    end

    def magias(sobrevivente)
      m = (sobrevivente.tutorial || {})['magias']
      m.is_a?(Hash) ? m : {}
    end

    def gastos(sobrevivente)
      Hash(magias(sobrevivente)['gastos'])
    end

    def extras(sobrevivente)
      Hash(magias(sobrevivente)['extras'])
    end

    def grava!(sobrevivente, mudancas)
      sobrevivente.update!(tutorial: (sobrevivente.tutorial || {}).merge('magias' => magias(sobrevivente).merge(mudancas).compact))
    end

    def inteiro!(valor)
      Integer(valor.to_s, exception: false) || raise(Recusa, 'circulo deve ser um inteiro')
    end
  end
end
