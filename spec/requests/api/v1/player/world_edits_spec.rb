require 'rails_helper'

RSpec.describe 'Salvamento do editor do mundo', type: :request do
  let(:user) { create(:user) }
  let(:document) { { alteracoes: { versao: 1, novas: [{ id: 'a', asset: 'arvore_jovem' }], removidas: ['arvore-1-2'], pintura: [{ id: 'traco' }], lagos: [{ id: 'lago' }], litoral: { a: { raio: 2 } } }, iluminacao: { campo: {} } } }
  let(:path) { '/api/v1/player/world_edits/1' }
  def save_doc(revision = 0, doc = document, who = user)
    put path, params: { world_edit: { revision: revision, document: doc } }, headers: bearer_headers_for(who), as: :json
  end

  it 'persiste todas as camadas por conta e semente e pode ler em outra sessão' do
    save_doc
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('world_edit', 'revision')).to eq(1)
    get path, headers: bearer_headers_for(user), as: :json
    expect(response.parsed_body.dig('world_edit', 'document')).to eq(document.deep_stringify_keys)
    get '/api/v1/player/world_edits/2', headers: bearer_headers_for(user), as: :json
    expect(response.parsed_body['world_edit']).to be_nil
    get path, headers: bearer_headers_for(create(:user)), as: :json
    expect(response.parsed_body['world_edit']).to be_nil
  end

  it 'recusa uma aba antiga sem sobrescrever a versão mais recente' do
    save_doc
    save_doc(0, document.merge(iluminacao: { campo: { antigo: true } }))
    expect(response).to have_http_status(:conflict)
    expect(WorldEdit.find_by!(user: user).revision).to eq(1)
    save_doc(1)
    expect(response).to have_http_status(:ok)
    expect(WorldEdit.find_by!(user: user).revision).to eq(2)
  end

  it 'recusa documento inválido e acesso sem autenticação' do
    save_doc(0, { alteracoes: [] })
    expect(response).to have_http_status(:unprocessable_entity)
    get path, as: :json
    expect(response).to have_http_status(:unauthorized)
  end
end
