# frozen_string_literal: true

require 'rails_helper'

# A conversa da forja (05/12/2026, a mesa): o ZaraGod não pode parar num "vou conferir". Se as rodadas de ferramenta
# acabam, a última vai com `tool_choice: none` e a resposta é o texto dela.
RSpec.describe Assistente::CriaItem do
  let(:mestre) { create(:user) }

  def mensagem(*blocos, parada: :end_turn)
    uso = double('uso', input_tokens: 10, output_tokens: 5, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
    double('mensagem', content: blocos, stop_reason: parada, usage: uso, model: 'claude-teste')
  end

  def texto(t)
    double('texto', type: :text, text: t)
  end

  def busca(n)
    double('chamada', type: :tool_use, id: "t#{n}", name: 'busca_no_catalogo', input: { 'tipo' => 'item', 'termo' => 'x' })
  end

  it 'na última rodada pede texto sem ferramentas e devolve a resposta, não o "vou conferir"' do
    pedidos = []
    respostas = Array.new(described_class::RODADAS - 1) do |i|
      mensagem(texto('Já vou conferir.'), busca(i), parada: :tool_use)
    end
    respostas << mensagem(texto('O jogador conjura pelo botão da barra de combate.'))
    mensagens_api = double('messages')
    allow(mensagens_api).to receive(:create) { |**p| pedidos << p; respostas.shift }
    allow(Assistente::CatalogoDaCriacao).to receive(:busca).and_return([])

    r = described_class.call(user: mestre, client: double('client', messages: mensagens_api),
                             mensagens: [{ role: 'user', content: 'Como o jogador usa a espada no combate?' }])

    expect(pedidos.size).to eq(described_class::RODADAS)
    expect(pedidos.first).not_to have_key(:tool_choice)
    expect(pedidos.last[:tool_choice]).to eq(type: :none)
    expect(r[:texto]).to eq('O jogador conjura pelo botão da barra de combate.')
    expect(r[:proposta]).to be_nil
  end
end
