# frozen_string_literal: true

FactoryBot.define do
  factory :vila do
    group
    nome { 'A vila' }
  end

  factory :vila_participante do
    vila
    user
  end

  # O sobrevivente válido mais simples: o humano padrão, a matriz na ordem, Atletismo e Sobrevivência; PV 8 + 0 (CON 10).
  factory :sobrevivente do
    vila
    user
    nome { 'Ana' }
    raca { 'human' }
    sub_raca { 'standard' }
    tracos { { 'deslocamento_ft' => 30, 'visao_no_escuro_ft' => 0, 'resistencias' => [] } }
    atributos { { 'str' => 15, 'dex' => 14, 'con' => 10, 'int' => 12, 'wis' => 13, 'cha' => 8 } }
    pericias { %w[athletics survival] }
    pv { 8 }
    pv_max { 8 }
  end
end
