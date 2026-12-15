# frozen_string_literal: true

require 'rails_helper'

# estudo "Dimraeth - Rede e multiplayer", M-12: o delta do mapa do servidor (exato por construção, ou nada)
RSpec.describe Servidores::DeltaDoMapa do
  let(:antes) do
    { 'alteracoes' => { 'versao' => 1, 'novas' => [{ 'id' => 'a', 'col' => 1 }, { 'id' => 'b', 'col' => 2 }], 'removidas' => %w[x y] },
      'iluminacao' => { 'tom' => 1 } }
  end

  it 'leva só o que mudou: tirados, trocados no lugar, os novos no fim; a iluminação inteira se mudou' do
    depois = { 'alteracoes' => { 'versao' => 1, 'novas' => [{ 'id' => 'b', 'col' => 9 }, { 'id' => 'c', 'col' => 3 }], 'removidas' => %w[x y z] },
               'iluminacao' => { 'tom' => 2 } }
    expect(described_class.call(antes, depois)).to eq(
      'alteracoes' => {
        'novas' => { 'lista' => { 'tira' => ['a'], 'troca' => [{ 'id' => 'b', 'col' => 9 }], 'poe' => [{ 'id' => 'c', 'col' => 3 }] } },
        'removidas' => { 'lista' => { 'tira' => [], 'troca' => [], 'poe' => ['z'] } },
      },
      'iluminacao' => { 'tom' => 2 }
    )
  end

  it 'a ordem que não fecha manda a chave inteira; a chave que sumiu apaga; o igual não vai' do
    depois = { 'alteracoes' => { 'versao' => 1, 'novas' => [{ 'id' => 'b', 'col' => 2 }, { 'id' => 'a', 'col' => 1 }] }, 'iluminacao' => { 'tom' => 1 } }
    expect(described_class.call(antes, depois)).to eq(
      'alteracoes' => { 'novas' => { 'valor' => depois['alteracoes']['novas'] }, 'removidas' => { 'apaga' => true } }
    )
  end

  it 'grande demais: nil (o cliente relê pelo GET)' do
    depois = antes.deep_dup
    depois['alteracoes']['novas'] += Array.new(2_000) { |i| { 'id' => "n#{i}", 'asset' => 'x' * 40 } }
    expect(described_class.call(antes, depois)).to be_nil
  end

  it 'o mapa_mudou leva o delta desde a revisão de antes' do
    dono = create(:user)
    servidor = Servidores::Cria.call(user: dono, semente: 3).first
    Servidores::SalvaMapa.call(servidor: servidor, revision: 0, document: antes, por: dono)
    depois = antes.deep_merge('iluminacao' => { 'tom' => 5 })
    expect { Servidores::SalvaMapa.call(servidor: servidor, revision: 1, document: depois, por: dono) }
      .to have_broadcasted_to(ServidorMapaChannel.stream_name(servidor)).with { |msg|
        payload = (msg['payload'] || msg[:payload]).with_indifferent_access
        expect(payload).to include(revision: 2, de: 1)
        expect(payload[:delta]).to eq('alteracoes' => {}, 'iluminacao' => { 'tom' => 5 })
      }
  end
end
