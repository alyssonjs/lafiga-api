# frozen_string_literal: true

require 'rails_helper'

# Entrar na vila (L1.7, DD-51): a vila nasce na primeira entrada; até 5 contas; entrar de novo não duplica.
RSpec.describe Vilas::Entra do
  let(:group) { create(:group, name: 'Os da Clareira') }

  it 'cria a vila com o nome do grupo e o participante' do
    user = create(:user)
    participante, criado, erro = described_class.call(group: group, user: user)

    expect([criado, erro]).to eq([true, nil])
    expect(participante.vila).to have_attributes(group_id: group.id, nome: 'Os da Clareira')
  end

  it 'entrar de novo devolve o mesmo participante' do
    user = create(:user)
    primeiro, = described_class.call(group: group, user: user)
    segundo, criado, = described_class.call(group: group, user: user)

    expect(segundo).to eq(primeiro)
    expect(criado).to be(false)
    expect(Vila.count).to eq(1)
  end

  it 'o sexto não entra' do
    5.times { described_class.call(group: group, user: create(:user)) }
    participante, criado, erro = described_class.call(group: group, user: create(:user))

    expect([participante, criado]).to eq([nil, false])
    expect(erro).to include('cheia')
    expect(group.vila.participantes.count).to eq(5)
  end
end
