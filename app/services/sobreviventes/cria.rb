# frozen_string_literal: true

module Sobreviventes
  # Cria o sobrevivente de um participante da vila (L1.10, `sobrevivencia.md` §4.1). Quem chama já conferiu que a conta
  # participa da vila. O estado inicial é o das colunas (saciado, hidratado, seco, exaustão 0, o sono em 0); o PV é
  # 8 + mod. de CON (RC-06) e o dado de vida é 1 (o d8 do nível 1).
  #
  # Com o `agora` (a hora real; plano D11, quem chama passa) e o relógio da vila (o `Mundo` do grupo), marca a primeira
  # virada do dia que o conta (às 4h seguintes, L1.11); a chave é da vila, então o segundo sobrevivente acha a mesma.
  # Marca também o clima de hoje e de amanhã pela semente da vila (L1.9).
  #
  # O ANTECEDENTE (DD-112, DD-116; `design/ui/README.md` §4; as regras em `Sobreviventes::Antecedente`) é obrigatório:
  # - `pericias` são as 2 LIVRES; as do antecedente que são da vila entram sozinhas (a livre que repete uma delas recusa:
  #   escolha outra), e as de fora das 6 vão para `pericias_mais_tarde`;
  # - `bonus` `{ modo: '2-1'|'1-1-1', atributos: [...] }` soma por cima da matriz padrão (no 2-1, o 1º leva +2); o PV já
  #   usa a CON com o bônus;
  # - `tracos_pessoais` `{ personalidade, ideal, vinculo, defeito }`, opcionais;
  # - a bolsa ganha o item útil e a lembrança (sem ouro); as ferramentas do antecedente entram aprendidas.
  #
  # Devolve `[sobrevivente, nil]` ou `[nil, erros]` (as mensagens, para o 422).
  module Cria
    module_function

    def call(vila:, user:, nome:, raca:, antecedente:, sub_raca: nil, atributos: {}, pericias: [], aparencia: {},
             bonus: {}, tracos_pessoais: {}, agora: nil)
      return [nil, ['já há um sobrevivente desta conta nesta vila']] if vila.sobreviventes.exists?(user_id: user.id)
      return [nil, ['falta o antecedente']] if antecedente.blank?

      antecedente = antecedente.to_s
      tracos = Raca.tracos(raca: raca.to_s, sub_raca: sub_raca.presence)
      bonus = hash_de(bonus)
      bonus_de_atributo = Antecedente.bonus(antecedente: antecedente, modo: bonus['modo'], atributos: bonus['atributos'])
      atributos = Antecedente.aplica(normaliza_atributos(atributos), bonus_de_atributo)
      livres = Array(pericias).map(&:to_s)
      repetidas = livres & Antecedente.pericias_da_vila(antecedente)
      return [nil, ["o antecedente já dá #{repetidas.join(', ')}; escolha outra"]] if repetidas.any?

      pv = Sobrevivente.pv_iniciais(atributos['con'])
      sobrevivente = vila.sobreviventes.new(
        user: user, nome: nome.to_s.strip, raca: raca.to_s, sub_raca: sub_raca.presence, tracos: tracos,
        atributos: atributos, pericias: Antecedente.pericias_da_vila(antecedente) + livres,
        aparencia: aparencia.presence || {}, pv: pv, pv_max: pv,
        posicao: agora && vila.mundo ? { 'dia_da_chegada' => Mundo::Clima.dia_da_chegada(vila.mundo.minuto_em(agora)) } : {},
        antecedente: antecedente, bonus_de_atributo: bonus_de_atributo, tracos_pessoais: tracos_de(tracos_pessoais),
        pericias_mais_tarde: Antecedente.pericias_mais_tarde(antecedente), ferramentas: Antecedente.ferramentas(antecedente),
      )
      # a bolsa na mesma transação: o item que falta no catálogo (ArgumentError) desfaz o sobrevivente
      salvou = Sobrevivente.transaction do
        next false unless sobrevivente.save

        poe_os_itens_iniciais!(sobrevivente)
        true
      end
      return [nil, sobrevivente.errors.full_messages] unless salvou

      marca_a_primeira_virada(vila, agora)
      [sobrevivente, nil]
    rescue ArgumentError => e
      [nil, [e.message]]
    rescue ActiveRecord::RecordNotUnique
      [nil, ['já há um sobrevivente desta conta nesta vila']]
    end

    # o item útil e a lembrança na bolsa (o catálogo da coleta e as lembranças semeados se faltarem)
    def poe_os_itens_iniciais!(sobrevivente)
      CatalogoDaColeta.garante!
      Antecedente.garante_as_lembrancas!
      Inventario.adiciona!(sobrevivente, Antecedente.itens_iniciais(sobrevivente.antecedente))
    end

    # os traços em texto, sem os vazios (o modelo recusa a chave que não é das 4)
    def tracos_de(tracos)
      hash_de(tracos).transform_values { |v| v.is_a?(String) ? v.strip : v }.reject { |_, v| v.blank? }
    end

    def hash_de(valor)
      h = valor.respond_to?(:to_unsafe_h) ? valor.to_unsafe_h : valor.to_h
      h.transform_keys(&:to_s)
    end

    def marca_a_primeira_virada(vila, agora)
      mundo = vila.mundo
      return if agora.nil? || mundo.nil?

      minuto = mundo.minuto_em(agora)
      Mundo::Agenda::ViradaDoDia.marca_a_proxima(mundo, vila, minuto)
      # o clima de hoje e de amanhã pela semente (L1.9); a primeira vez grava o dia da chegada (a primeira noite, DD-12)
      Mundo::Agenda::Clima.garante!(mundo, vila, minuto)
    end

    # As chaves em texto e os valores inteiros; um valor que não é inteiro fica de fora e a validação da matriz recusa.
    def normaliza_atributos(atributos)
      hash_de(atributos).each_with_object({}) do |(k, v), out|
        valor = v.is_a?(String) && v.match?(/\A-?\d+\z/) ? v.to_i : v
        out[k.to_s] = valor if valor.is_a?(Integer)
      end
    end
  end
end
