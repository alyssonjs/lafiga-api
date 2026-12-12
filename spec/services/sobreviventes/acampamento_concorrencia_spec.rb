# frozen_string_literal: true

require 'rails_helper'

# A revisão às cegas do L1.13 (defeito 4): duas colocações AO MESMO TEMPO em blocos vizinhos cuja pegada se cruza na
# borda (o alpendre de 2 colunas com o pé em (39, 5) ocupa (40, 5), que é do bloco ao lado). Cada uma trava o bloco do
# seu pé; se a trava não cobrir a pegada inteira, as duas leem o chão livre e gravam por cima uma da outra.
#
# Precisa de duas conexões de verdade (uma por thread), então NÃO roda na transação do exemplo: o que ele cria é
# apagado no fim, tabela por tabela, só as linhas novas (o `id` acima do maior de antes).
RSpec.describe Sobreviventes::Acampamento do
  self.use_transactional_tests = false

  # as linhas de antes, por tabela (só as de `id` inteiro)
  def maiores_ids
    c = ActiveRecord::Base.connection
    c.tables.each_with_object({}) do |t, h|
      next unless c.columns(t).any? { |col| col.name == 'id' && col.sql_type.match?(/int/) }

      h[t] = c.select_value("SELECT COALESCE(MAX(id), 0) FROM #{c.quote_table_name(t)}").to_i
    end
  end

  # apaga as linhas novas; a chave estrangeira pede a ordem certa, então repete até não sobrar nada
  def apaga_o_que_criou!(antes)
    c = ActiveRecord::Base.connection
    pendentes = antes.keys
    10.times do
      pendentes = pendentes.reject do |t|
        c.execute("DELETE FROM #{c.quote_table_name(t)} WHERE id > #{antes[t]}")
        true
      rescue ActiveRecord::InvalidForeignKey
        false
      end
      break if pendentes.empty?
    end
    raise "sobrou lixo em #{pendentes.join(', ')}" if pendentes.any?
  end

  before(:all) { @antes = maiores_ids }
  after(:all) { apaga_o_que_criou!(@antes) }

  let(:m0)     { 345_720 }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: Time.utc(2026, 10, 9, 12), minuto_na_epoca: m0, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, user: create(:user), nome: 'Ana') }
  let!(:bruno) { create(:sobrevivente, vila: vila, user: create(:user), nome: 'Bruno') }
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let!(:blocos) { [0, 1].map { |bc| create(:mapa_bloco, battle_map: mapa, bc: bc, bl: 0) } }

  # As duas threads só leem o chão quando as duas já entraram (ou depois de 2 s: com a trava certa, a segunda espera
  # a primeira no bloco e nunca chega aqui antes do commit dela).
  let(:barreira) do
    trava = Mutex.new
    sinal = ConditionVariable.new
    chegaram = 0
    lambda do
      trava.synchronize do
        chegaram += 1
        sinal.broadcast
        prazo = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
        while chegaram < 2
          falta = prazo - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          break unless falta.positive?

          sinal.wait(trava, falta)
        end
      end
    end
  end

  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    Sobreviventes::Inventario.adiciona!(ana, 'alpendre-de-galhos' => 1)
    Sobreviventes::Inventario.adiciona!(bruno, 'fogueira-montada' => 1)
    espera = barreira
    allow(described_class).to receive(:pecas_perto).and_wrap_original do |original, *args|
      espera.call
      original.call(*args)
    end
  end

  it 'um alpendre em (39, 5) e uma fogueira em (40, 5) ao mesmo tempo: uma entra, a outra é recusada' do
    pedidos = [[ana, 39, 'alpendre-de-galhos'], [bruno, 40, 'fogueira-montada']]
    saidas = pedidos.map do |quem, col, item|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.coloca!(Sobrevivente.find(quem.id), mapa: MapaBloco.find(blocos[0].id).battle_map, col: col,
                                                               lin: 5, item: item, minuto: m0)
          :entrou
        rescue Sobreviventes::Coleta::Recusa => e
          e.message
        end
      end
    end.map(&:value)

    expect(saidas.count(:entrou)).to eq(1)
    expect(saidas.reject { |s| s == :entrou }.first).to match(/já há uma peça aqui/)
    pecas = blocos.map(&:reload).flat_map(&:objetos).select { |o| o['tipo'] == MapaBloco::PECA }
    expect(pecas.size).to eq(1)
  end
end
