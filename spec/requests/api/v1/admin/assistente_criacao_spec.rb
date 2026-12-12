# frozen_string_literal: true

require 'rails_helper'

# O ZaraGod criador na sessão (C1 03/12/2026): o laço de ferramentas com o Claude falso e o confirmar.
RSpec.describe 'Api::V1::Admin::AssistenteCriacao', type: :request do
  include LafigaTestCatalog

  let(:dm_role) { Role.find_by(name: 'DM') || create(:role, name: 'DM') }
  let(:mestre) { create(:user, role: dm_role) }
  let(:jogador) { create(:user) }
  let(:schedule) { create(:schedule) }

  let(:goblin) do
    {
      'nome' => 'Goblin Sangrador', 'tamanho' => 'small', 'tipo' => 'Humanoide', 'nd' => '1', 'ca' => 15, 'pv' => 14,
      'deslocamento' => '9', 'atributos' => { 'str' => 8, 'dex' => 14, 'con' => 10, 'int' => 10, 'wis' => 8, 'cha' => 8 },
      'acoes' => [{ 'nome' => 'Cimitarra', 'acerto' => '+4', 'dano' => '1d6+2', 'tipo_de_dano' => 'cortante', 'alcance' => '1,5 m' },
                  { 'nome' => 'Fuga Ágil', 'descricao' => 'Desengaja como ação bônus.' }],
      'itens' => ['Lâmina Sangrenta']
    }
  end
  let(:lamina) do
    { 'nome' => 'Lâmina Sangrenta', 'raridade' => 'uncommon', 'categoria' => 'weapon', 'descricao' => '+3 sangramento.',
      'efeitos' => [{ 'kind' => 'passive_feature', 'name' => 'Sangria', 'desc' => '+3 no 2º acerto no mesmo alvo.' }] }
  end
  let(:proposta_do_goblin) { { 'tipo' => 'monstro', 'monstro' => goblin, 'itens_novos' => [lamina] } }

  around do |ex|
    antes = ENV['ANTHROPIC_API_KEY']
    ENV['ANTHROPIC_API_KEY'] = 'chave-de-teste'
    ex.run
    ENV['ANTHROPIC_API_KEY'] = antes
  end

  def uso
    double(input_tokens: 100, output_tokens: 50, cache_read_input_tokens: 0, cache_creation_input_tokens: 0)
  end

  def chamada(id, input)
    double(type: :tool_use, id: id, name: :propoe_criacao, input: input)
  end

  def mensagem(stop, content)
    double(stop_reason: stop, model: :'claude-sonnet-5-5', content: content, usage: uso)
  end

  describe 'POST /api/v1/admin/assistente/criacao' do
    it 'jogador recebe 403' do
      post '/api/v1/admin/assistente/criacao', params: { mensagens: [{ role: 'user', content: 'um goblin' }] },
                                               headers: bearer_headers_for(jogador), as: :json
      expect(response).to have_http_status(:forbidden)
    end

    it 'devolve o erro de validação ao Claude e entrega a proposta válida' do
      invalida = proposta_do_goblin.merge('monstro' => goblin.merge('ca' => 0))
      messages = double
      allow(messages).to receive(:create).and_return(
        mensagem(:tool_use, [chamada('t1', invalida)]),
        mensagem(:tool_use, [double(type: :text, text: 'Pronto.'), chamada('t2', proposta_do_goblin)])
      )
      allow(Anthropic::Client).to receive(:new).and_return(double(messages: messages))

      post '/api/v1/admin/assistente/criacao', params: { mensagens: [{ role: 'user', content: 'um goblin ND 1' }] },
                                               headers: bearer_headers_for(mestre), as: :json

      expect(response).to have_http_status(:created)
      r = JSON.parse(response.body)['resposta']
      expect(r['proposta']['monstro']['nome']).to eq('Goblin Sangrador')
      expect(r['previa']).to be_present
      expect(r['avisos'].join).to include('passive_feature')
      expect(messages).to have_received(:create).twice
      expect(AssistenteUso.where(user: mestre, tipo: 'criacao').count).to eq(1)
    end
  end

  describe 'POST /api/v1/admin/assistente/criacao/confirmar' do
    it 'cria o item mágico, o monstro homebrew e o NPC da sessão' do
      expect do
        post '/api/v1/admin/assistente/criacao/confirmar',
             params: { schedule_id: schedule.id, proposta: proposta_do_goblin },
             headers: bearer_headers_for(mestre), as: :json
      end.to change(MagicItem, :count).by(1).and change(Monster, :count).by(1).and change(CombatNpc, :count).by(1)

      expect(response).to have_http_status(:created)
      npc = CombatNpc.last
      expect(npc.attacks.first['damage_dice']).to eq('1d6+2')
      expect(npc.speed).to eq(30)
      expect(npc.notes).to include('Lâmina Sangrenta')
      expect(Monster.find_by(slug: npc.monster_id).source).to eq('homebrew')
    end

    it 'cria o aliado NPC do mestre pelo wizard e liga à sessão' do
      human_standard_subrace
      barbarian_klass
      acolyte_background
      lawful_good_alignment
      proposta = {
        'tipo' => 'aliado',
        'aliado' => {
          'nome' => 'Drugor', 'raca' => 'human', 'sub_raca' => 'standard', 'classe' => 'barbarian', 'nivel' => 1,
          'antecedente' => 'acolyte', 'alinhamento' => 'lg', 'metodo_atributos' => 'padrao',
          'atributos_base' => { 'str' => 15, 'dex' => 13, 'con' => 14, 'int' => 8, 'wis' => 12, 'cha' => 10 },
          'pericias' => %w[Atletismo Intimidação]
        }
      }

      post '/api/v1/admin/assistente/criacao/confirmar', params: { schedule_id: schedule.id, proposta: proposta },
                                                         headers: bearer_headers_for(mestre), as: :json

      expect(response).to have_http_status(:created), response.body
      char = Character.find(JSON.parse(response.body)['criacao']['character_id'])
      expect(char.user_id).to eq(mestre.id)
      expect(char.name).to eq('Drugor')
      if Schedule.supports_linked_npc_sheet_ids?
        expect(schedule.reload.linked_npc_sheet_ids_normalized).to include(char.id)
      end
    end
  end
end
