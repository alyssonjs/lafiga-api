Rails.application.routes.draw do
  # Lightweight healthcheck used by Docker healthchecks, Caddy upstream probes,
  # and uptime monitors. Returns 200 with no DB hit. Touch DB at /up?db=1.
  get '/up', to: ->(env) {
    if env['QUERY_STRING'].to_s.include?('db=1')
      ActiveRecord::Base.connection.execute('SELECT 1')
    end
    [200, { 'Content-Type' => 'application/json' }, [%({"status":"ok"})]]
  }

  mount ActionCable.server => '/cable'

  resources :users, only: [:show, :update, :index, :create], param: :_username
  post '/authenticate', to: 'authentication#login'
  post '/auth/logout', to: 'authentication#logout'
  post '/auth/signup', to: 'authentication#signup'

  namespace :api do
    namespace :v1 do
      # Single source of truth do estado de autenticação a partir do servidor.
      # Front consome após boot/login para derivar `role`/`permissions` em vez
      # de confiar em localStorage. Ver `Api::V1::MeController`.
      get 'me', to: 'me#show'
      post 'assistente', to: 'assistente#create'
      post 'assistente/confirmar', to: 'assistente#confirmar'
      get 'assistente/mensagens', to: 'assistente#mensagens'
      # Preferências de UI da própria conta (hoje só `combat_hotbar`). Ativação,
      # por DM, do novo hotbar de combate — persistida na conta (segue o DM).
      patch 'me/ui_preferences', to: 'me#update_ui_preferences'

      namespace :admin do

        # Catálogo de proficiências — SÓ MESTRE. O `destroy` AVISA em vez de

        # bloquear: ver o comentário no controller.

        resources :proficiencies, only: %i[index show create update destroy] do
          collection do
            # As fontes que EXISTEM, para o seletor encadeado.
            get :source_options
          end
          member do
            post   'sources',            to: 'proficiencies#add_source'
            delete 'sources/:source_id', to: 'proficiencies#remove_source'
          end
        end
        get 'dm_user_picker', to: 'dm_user_picker#index'
        resources :dm_users, only: %i[index show create update] do
          # Os papéis que o Mestre pode atribuir (lista branca, sem os legados).
          collection { get :roles }
          member do
            post :reset_password
          end
        end
        resources :users, only: [:index, :show, :update]
        resource :dm_progression_settings, only: [:show, :update], controller: 'dm_progression_settings'
        # O ZaraGod: a personalidade editável (DM/Admin) e a ajuda na escrita da wiki (DM/Admin/Editor).
        get 'assistente/configuracao', to: 'assistente_configuracao#show'
        patch 'assistente/configuracao', to: 'assistente_configuracao#update'
        post 'assistente/wiki', to: 'assistente_wiki#create'
        # O ZaraGod criador na sessão (DM/Admin): propõe o aliado ou o monstro; o confirmar grava.
        post 'assistente/criacao', to: 'assistente_criacao#create'
        post 'assistente/criacao/confirmar', to: 'assistente_criacao#confirmar'
        resources :characters, only: [:index, :show, :create, :update, :destroy] do
          collection do
            post :provision
          end
          resource :dm_notes, only: [:show, :update], controller: 'character_dm_notes'
          resource :dm_level_unlock, only: [:create, :destroy], controller: 'character_dm_level_unlocks'
        end
        resources :groups, only: [:index, :show, :create, :update, :destroy] do
          member do
            post :add_character
            post :remove_character
          end
          resources :campaign_notes, only: [:index, :create]
        end
        resources :campaign_notes, only: [:show, :update, :destroy]
        resources :bug_reports, only: [:index, :show, :update]
        resources :schedules, only: [:index, :show, :create, :update, :destroy]
        resources :magic_items, only: [:index, :show, :create, :update, :destroy] do
          collection do
            post :bulk_import
          end
        end
        # Catálogo de companheiros (montaria, familiar, companheiro animal…).
        # Só o Mestre cria — leitura fica no namespace público.
        resources :companion_templates, only: [:index, :show, :create, :update, :destroy]
        # NPC básico: só o Mestre. Não há irmão em `public/` de propósito.
        resources :basic_npcs, only: [:index, :show, :create, :update, :destroy]
        post   'catalog_items', to: 'catalog_items#create'
        get    'catalog_items/:api_index', to: 'catalog_items#show',    constraints: { api_index: %r{[^/]+} }
        match  'catalog_items/:api_index', to: 'catalog_items#update',  via: %i[put patch], constraints: { api_index: %r{[^/]+} }
        delete 'catalog_items/:api_index', to: 'catalog_items#destroy', constraints: { api_index: %r{[^/]+} }
        resources :monsters, only: [:index, :show, :create, :update, :destroy] do
          collection do
            post :bulk_import
          end
        end
        resources :feats, only: [:index, :show, :create, :update, :destroy]
        resources :spells, only: [:index, :show, :create, :update, :destroy] do
          collection do
            # As fontes que EXISTEM, para o seletor encadeado (fase 2 das magias).
            get :source_options
          end
          member do
            post   'sources',            to: 'spells#add_source'
            delete 'sources/:source_id', to: 'spells#remove_source'
          end
        end
        resources :sheet_items, only: [:index, :create, :update, :destroy] do
          member do
            post :equip
            post :unequip
            post :attune
            post :unattune
            post :bind_pact_weapon
            post :unbind_pact_weapon
            post :allocate_ammunition
            post :stow_on_mount
            post :stow_in_bag
            post :stow_on_belt
            post :draw_from_belt
            post :stow_on_bag_slot
            post :spend_use
            post :write_book
            post :transfer_liquid
            post :merge
            post :split
            # as cores DESTE exemplar (05/10): o jogador pinta a armadura dele
            patch :lpc_cores
          end
          collection do
            post :grant
            post :reorder
          end
        end
        resources :races, only: [:index, :show, :create, :update, :destroy]
        resources :sub_races, only: [:index, :show, :create, :update, :destroy]
        resources :klasses, only: [:index, :show, :create, :update, :destroy] do
          member do
            post :level_features
            patch 'level_features/:feature_id', action: :update_level_feature
            delete 'level_features/:feature_id', action: :destroy_level_feature
          end
        end
        resources :sub_klasses, only: [:index, :show, :create, :update, :destroy] do
          member do
            post :level_features
            patch 'level_features/:feature_id', action: :update_level_feature
            delete 'level_features/:feature_id', action: :destroy_level_feature
          end
        end
        # Fase 2.6 — biblioteca de assets do Map Builder (upload do DM).
        # `image` é PÚBLICO (serve a imagem com cache imutável — evita o redirect
        # 302 do ActiveStorage); o resto exige DM site-wide.
        resources :map_assets, only: [:index, :create, :update, :destroy] do
          member { get :image }
          member { get :thumb }
        end
        resources :backgrounds, only: [:index, :show, :create, :update, :destroy]
        # Receitas de criação (o catálogo que o Mestre escreve) + a busca de
        # itens do banco para os seletores de produto e de material.
        resources :crafting_recipes, only: %i[index show create update destroy] do
          collection { get :items }
        end
        resources :wiki_sections, only: %i[create update destroy] do
          collection do
            post :reorder
          end
        end
        # O texto da wiki (o lápis). `:id` é o SLUG do artigo e `section` viaja
        # junto — o front nunca conheceu a chave primária. Mestre OU Editor.
        resources :wiki_articles, only: %i[create update destroy]
        resources :sheets, only: [:index, :show, :create, :update, :destroy] do
          member do
            get :summary
            get  :wallet, to: 'wallets#show'
            put  :wallet, to: 'wallets#update'
            get  :xp,     to: 'xp#show'
            put  :xp,     to: 'xp#update'

            # Sobrescritas do Mestre (PV máx, deslocamento, atributos). Só no
            # namespace admin: a MARCA na ficha é para todos, a escrita é dele.
            patch  :dm_overrides, to: 'sheet_dm_overrides#update'
            delete :dm_overrides, to: 'sheet_dm_overrides#destroy'
            # MEMBRO PERDIDO (04/10): o Mestre marca, a aparência leva — e o desenho do LPC some com o membro.
            patch  :membros, to: 'sheet_membros#update'
            # Horas de treino caso a caso: o catálogo diz o padrão, isto é a
            # exceção deste personagem.
            patch  :training, to: 'sheet_training#update'
            delete :training, to: 'sheet_training#destroy'
            # Proficiência concedida pelo Mestre, avulsa — fora da regra de
            # classe/raça e SEM fingir que veio de lá.
            patch  :dm_proficiencies, to: 'sheet_dm_proficiencies#update'
            delete :dm_proficiencies, to: 'sheet_dm_proficiencies#destroy'
            # Reposição da perícia que a subclasse concedeu em duplicado.
            patch  :skill_replacements, to: 'sheet_skill_replacements#update'
            # CRIAÇÕES: receitas que a ficha conhece e o que está sendo criado.
            # Só o Mestre escreve; o jogador lê em `player/sheets/:id/crafting`.
            post   'crafting/recipes',                   to: 'sheet_crafting#teach'
            delete 'crafting/recipes/:recipe_id',        to: 'sheet_crafting#forget'
            post   'crafting/crafts',                    to: 'sheet_crafting#start'
            patch  'crafting/crafts/:craft_id',          to: 'sheet_crafting#update_craft'
            post   'crafting/crafts/:craft_id/complete', to: 'sheet_crafting#complete'
            delete 'crafting/crafts/:craft_id',          to: 'sheet_crafting#cancel'
          end
          resources :coin_pouches, only: [:create, :update, :destroy]
        end
        resources :sheet_klasses, only: [:index, :show, :create, :update, :destroy]
        resources :roles, only: [:index]
        resources :date_dimensions, only: [:index, :update] do
          collection do
            post :set_availability_by_date
          end
        end
      end

      namespace :player do
        patch 'password', to: 'passwords#update'
        patch 'profile', to: 'profiles#update'

        # Web Push (lembretes de sessão) — assinatura por device do usuário.
        get    'push_subscriptions/vapid_public_key', to: 'push_subscriptions#vapid_public_key'
        post   'push_subscriptions',                  to: 'push_subscriptions#create'
        delete 'push_subscriptions',                  to: 'push_subscriptions#destroy'
        resources :characters, only: [:index, :show, :create, :update, :destroy] do
          collection do
            post :provision
          end
          resources :diary_entries, only: [:index, :show, :create, :update, :destroy]
        end
        # Per-step draft endpoint (creation + surgical edit). See
        # api/app/controllers/api/v1/player/character_drafts_controller.rb.
        resources :character_drafts, only: [:show, :update] do
          member do
            post :provision
          end
        end
        resources :schedules, only: [:index, :show, :create, :update, :destroy] do
          # Sessões-fantasma de teste (só DM): criar e listar as próprias.
          collection do
            get  'sandbox', action: :sandbox_index
            post 'sandbox', action: :create_sandbox
          end
          member do
            post :start
            post :complete
            post :cancel
            # Mapas da sessão: vincular / desvincular / trocar o ativo (DM).
            post   'battle_maps',                to: 'schedules#attach_battle_map'
            delete 'battle_maps/:battle_map_id', to: 'schedules#detach_battle_map'
            post   'activate_battle_map',        to: 'schedules#activate_battle_map'
          end

          # Endpoints de combate em tempo real (Fase 1B). Aninhados sob
          # schedule porque combat_state é 1:1 com Schedule e todas as
          # entidades (combatants, npcs, logs) pertencem a uma sessão.
          # Authorization centralizada em Combat::BaseController.
          scope module: 'combat' do
            resource :combat_state, only: [:show], controller: 'combat_states' do
              post :begin
              post :finish
              post :advance_turn
              post :set_round
              put :update_movement_ledger
            end

            # Interação de combate activa (Fase 1 — disputa Empurrar/Agarrar).
            # Vive em CombatState#active_interaction; sync via state_changed.
            put    'combat/active_interaction',         to: 'interactions#upsert'
            post   'combat/active_interaction/respond', to: 'interactions#respond'
            delete 'combat/active_interaction',         to: 'interactions#clear'

            resources :combat_combatants, only: [:index, :create, :update, :destroy] do
              member do
                post :apply_damage
                post :apply_typed_damage          # SERVER-AUTH — ataque multi-parcela tipado (mitiga no servidor)
                post :resolve_pending_save        # SERVER-AUTH — TR + dano + clear do pending atomicos
                post :roll_pending_save           # SERVER-AUTH — o d20 do TR rolado no servidor, sem aplicar
                post :roll_initiative             # SERVER-AUTH — a iniciativa rolada no servidor (Dados::Rola)
                post :consume_bardic_inspiration  # SERVER-AUTH — gasta o dado sob lock (1 vez só)
                patch :turn_state                 # SERVER-AUTH — ops granulares versionadas (set/merge/delete)
                post :heal
                post :record_death_save
                post :cast_spell                  # Fase 6D — consome spell slot em runtime_state
                post :record_concentration_save   # Fase 6F — resolve CON save após dano
                post :resolve_spell               # Doc 56 — SERVER-AUTH: o núcleo das regras de magia (mini_racer)
              end
              collection do
                post :reorder
              end
            end

            resources :combat_npcs, only: [:index, :show, :create, :update, :destroy] do
              member do
                post :defeat
                post :revive
              end
              collection do
                # Invocar um companion da ficha como NPC COM DONO. Fica fora do
                # `create` (só-DM) de proposito: um invocado e do JOGADOR.
                post :summon
              end
            end

            resources :session_logs, only: [:index, :create]
          end

          # Histórico + comando durável de rolagem. ActionCable distribui os
          # resultados confirmados e continua atendendo eventos efêmeros.
          # `rolar` (L0.6): o SERVIDOR rola a expressão e o item sai com o selo.
          resources :session_feed_items, only: [:index, :create] do
            collection { post :rolar }
          end
        end
        resources :world_edits, only: [:show, :update]
        # A VILA do jogo nas duas casas (o resto do DD-138, `DonoDaVila`): a do grupo antigo e a do servidor; os controllers
        # são os mesmos, o dono sai do `group_id` ou do `servidor_id`
        concern :vila_do_jogo do
          # A vila do jogo (L1.7, só o servidor; DD-51) e o sobrevivente da conta nela (L1.10)
          resource :vila, only: [:show], controller: 'group_vilas' do
            post :entrar
            get :criacao, to: 'group_sobreviventes#criacao'
            resource :sobrevivente, only: [:show, :create, :update], controller: 'group_sobreviventes' do
              post :vestir
              post :tirar
            end
            # L1.11 (as necessidades): as rotas do comer, do beber, do deitar e do batimento entram aqui
            resource :necessidades, only: [:show], controller: 'group_necessidades' do
              post :comer
              post :beber
              post :deitar
              post :levantar
              post :batimento
            end
            # L1.15: o progresso e os relatos da primeira noite
            get :tutorial, to: 'group_primeira_noite#tutorial'
            post :tutorial, to: 'group_primeira_noite#atualiza_tutorial'
            get :vila_da_coluna, to: 'group_primeira_noite#vila_da_coluna'
            post 'tutorial/entrega', to: 'group_primeira_noite#entrega'
            post :telemetria, to: 'group_primeira_noite#telemetria'
            get :manha, to: 'group_primeira_noite#manha'
            post 'manha/vista', to: 'group_primeira_noite#manha_vista'
            # R3 (os moradores da vila da coluna): a lista, abrir a porta do trancado e socorrer o caído
            get :moradores, to: 'group_moradores#index'
            post 'moradores/:npc/abre', to: 'group_moradores#abre'
            post 'moradores/:npc/socorre', to: 'group_moradores#socorre'
            # R8 (a Lia, o guarda e o companheiro): dar 2 porções à Lia, acolher os andarilhos e as duas ordens do companheiro
            post 'moradores/:npc/alimenta', to: 'group_moradores#alimenta'
            post 'andarilhos/acolhe', to: 'group_moradores#acolhe'
            post 'companheiro/seguir', to: 'group_moradores#seguir'
            post 'companheiro/ficar', to: 'group_moradores#ficar'
            unless Rails.env.production?
              post 'dev/andarilhos/chama', to: 'group_moradores#dev_chama_andarilhos'
              post 'dev/moradores/chega_ja', to: 'group_moradores#dev_chega_ja'
            end
            # R7 (as oficinas dos artesãos): o depósito, a encomenda, o canteiro da horta, a colheita e o minério do veio
            get :oficinas, to: 'group_oficinas#show'
            post 'oficinas/deposita', to: 'group_oficinas#deposita'
            post 'oficinas/retira', to: 'group_oficinas#retira'
            post 'oficinas/encomenda', to: 'group_oficinas#encomenda'
            post 'oficinas/canteiro', to: 'group_oficinas#canteiro'
            post 'oficinas/colhe', to: 'group_oficinas#colhe'
            post 'oficinas/extrai', to: 'group_oficinas#extrai'
            post 'dev/oficinas/lote_ja', to: 'group_oficinas#dev_lote_ja' unless Rails.env.production?
            get :ausencia, to: 'group_primeira_noite#ausencia'
            post 'ausencia/vista', to: 'group_primeira_noite#ausencia_vista'
            # L1.12 (a coleta manual e o crafting pessoal): coletar no bloco, a água, fabricar sem oficina
            resource :coleta, only: [:show], controller: 'group_coleta' do
              post :coletar
              post :agua
              post :cavar
              post :fabricar
              # um item na mão e um coletável no bloco, para testar antes do gerador e da tela: fora da produção
              unless Rails.env.production?
                post :dar
                post :por
              end
            end
            # L1.15b (a caça): espantar, atacar, esfolar e pôr um bicho fora da produção
            resource :caca, only: [], controller: 'group_caca' do
              post :espantar
              post :atacar
              post :esfolar
              post :abate
              post :rastreia
              post :fareja
              post :conjura
              post :encontro
              post :desfecho
              post :renova
              get :volta
              unless Rails.env.production?
                post :por
                post :saque
                post :levar
                post :vitoria
              end
            end
            unless Rails.env.production?
              resource :matilha, only: [], controller: 'group_matilha' do
                post :soltar
                post :tique
                post :onda
              end
            end
            # L1.13 (a fogueira e o abrigo): a faixa térmica, as peças do acampamento, o fogo e o abrigo
            resource :acampamento, only: [:show], controller: 'group_acampamento' do
              post :colocar
              post :recolher
              post :acender
              # a paliçada do jogador (R4): o portão abre e fecha; a tocha de poste se acende perto de fogo
              post :portao
              post :acender_tocha
              post :alimentar
              post :apagar
              post :abrigar
              post :sair_do_abrigo
              post :posicao
              # a fogueira salva (doc 54 S5a): o ponto de volta
              post :salvar
              # o clima na mão, antes do L1.9 (o clima pela semente): fora da produção
              post :clima unless Rails.env.production?
            end
            # L1.9 (o clima pela semente): o de agora, o que faz nas tarefas e o previsto de hoje e de amanhã
            resource :clima, only: [:show], controller: 'group_clima'
            # R6 (a classe e o nível 1): o catálogo e o estado, a escolha, o Retomar o Fôlego e a Mão Mágica; `abrir` e `prova`
            # (soltar o lobo da prova da arma) só fora da produção
            resource :classe, only: [:show], controller: 'group_classe' do
              post :escolher
              post :folego
              post :mao_magica
              unless Rails.env.production?
                post :abrir
                post :prova
              end
            end
            # doc 52 C6.2a: o livro de espaços único do sobrevivente (todas as magias)
            resource :magias, only: [:show], controller: 'group_magias' do
              post :gasta
              post :cria
              post :devolve
              post :recuperacao_arcana
              post :concentra
              post :encerra
            end
            # L1.14 (a saúde e a morte): as rotas do estabilizar e do recolher o corpo entram aqui
            resource :saude, only: [:show], controller: 'group_saude' do
              post :estabilizar
              post :recolher
              post :descanso_curto
              # o dano e a cura à mão, para testar a morte antes do combate (a Fase 4): fora da produção
              unless Rails.env.production?
                post :dano
                post :cura
              end
            end
          end
        end
        # o SERVIDOR do jogo (DD-138): o da conta e os em que ela entrou; entrar pelo código; o mapa do mundo, um por servidor
        resources :servidores, only: [:index, :create] do
          collection do
            post :entrar
            # o catálogo da criação ANTES do servidor existir (20/10, a mesa: o mundo só nasce depois do personagem)
            get :criacao, to: 'group_sobreviventes#criacao'
          end
          resource :mapa, only: [:show, :update], controller: 'servidor_mapas'
          # o relógio (DD-149): acertar o dia e a hora pela edição do mapa
          resource :relogio, only: [:update], controller: 'servidor_relogios'
          # o chão do gerador (DD-153): a página do dono manda a água, a zona e a colisão dos blocos
          resource :chao, only: [:show, :update], controller: 'servidor_chaos'
          # o combate compartilhado (doc 28, MW5): o encontro com anfitrião, a semente dos dados e a versão
          resources :encontros, only: [:show, :create], controller: 'servidor_encontros' do
            member do
              post :entra
              post :passo
              post :intencao
              post :pulso
              post :assume
              post :fim
              post :conjura   # doc 56: a magia resolvida pelo núcleo das regras, com a semente e o contador do encontro
            end
          end
          # a vila, o sobrevivente, as necessidades, a coleta, o acampamento, o clima e a saúde (o resto do DD-138)
          concerns :vila_do_jogo
        end
        resources :schedule_characters, only: [:index, :show, :update]
        resources :groups, only: [:index, :show, :create, :update, :destroy] do
          member do
            get  :timeline
            get  :last_session
            post :add_character
            post :remove_character
          end
          resources :campaign_notes, only: [:index, :create]
        end
        resources :campaign_notes, only: [:show, :update, :destroy]
        # Depósitos móveis do grupo (carroça, carruagem…). Autorização por
        # PERTENCER AO GRUPO — a carroça é compartilhada, então não é posse de
        # item que manda aqui.
        resources :groups, only: [] do
          resources :carts, only: [:index, :create, :update, :destroy],
                    controller: 'group_carts' do
            member do
              get :items
              post :stow
            end
          end
          # O relógio da vila (L0.3): a âncora do mundo do grupo e o agora do servidor; a hora sai de conta no front
          resource :mundo, only: [:show], controller: 'group_mundos'
          # Os mapas da vila do grupo (L1.2): a lista deles, à parte da biblioteca de mapas de sempre
          get 'mapas_da_vila', to: 'group_mapas_da_vila#index'
          concerns :vila_do_jogo
        end
        resources :bug_reports, only: [:index, :create]
        resources :sheets, only: [:index, :show, :create, :update, :destroy] do
          resources :companions, only: [:index, :create, :update, :destroy],
                    controller: 'sheet_companions'
          member do
            get :summary
            post :assign_background
            post :assign_feat
            get  :wallet, to: 'wallets#show'
            put  :wallet, to: 'wallets#update'

            # Runtime state (Fase A): coexiste com hp_current/temp_hp em
            # sheets, mas trata tudo MENOS HP. Veja
            # api/app/controllers/api/v1/player/sheet_runtime_states_controller.rb
            get   :runtime,            to: 'sheet_runtime_states#show'
            patch :runtime,            to: 'sheet_runtime_states#update'
            post  'runtime/short_rest', to: 'sheet_runtime_states#short_rest'
            post  'runtime/long_rest',  to: 'sheet_runtime_states#long_rest'

            # Oficina da ficha, só leitura (dono ou Mestre).
            get :crafting, to: 'sheet_crafting#show'
            # O VISUAL do membro substituído (05/10): material e cor — o resto é do Mestre (admin).
            patch :membros, to: 'sheet_membros#update'
          end
          collection do
            get :available_feats
          end
        end
        resources :sheet_klasses, only: [:index, :show, :create, :update, :destroy]
        resources :sheet_known_spells, only: [:index, :create, :destroy] do
          member do
            post :use
            post :restore
          end
        end
        resources :sheet_prepared_spells, only: [:index, :create, :destroy]
        resources :characters_features, only: [:index, :update]

        # Allow destroying a feat assigned to a sheet
        resources :sheet_feats, only: [:destroy]

        resources :sheet_items, only: [:index, :create, :update, :destroy] do
          member do
            post :equip
            post :unequip
            post :attune
            post :unattune
            post :bind_pact_weapon
            post :unbind_pact_weapon
            post :allocate_ammunition
            post :stow_on_mount
            post :stow_in_bag
            post :stow_on_belt
            post :draw_from_belt
            post :stow_on_bag_slot
            post :spend_use
            post :write_book
            post :transfer_liquid
            post :merge
            post :split
            # as cores DESTE exemplar (05/10): o jogador pinta a armadura dele
            patch :lpc_cores
          end
          collection do
            post :reorder
          end
        end

        resources :channels, only: [:index, :create] do
          collection do
            post :direct
          end
          resources :channel_messages, path: 'messages', only: [:index, :create]
        end

        # BattleMap (Mapa Tatico) — persistencia server-first dos mapas usados
        # na sessao. Member: duplicate; Collection: import_legacy (one-shot
        # do localStorage para o backend); Member: move_token (endpoint hot
        # path para arrasto de token, evita PATCH do tokens inteiro).
        resources :battle_maps, only: [:index, :show, :create, :update, :destroy] do
          # os BLOCOS do mapa da vila (L1.2): a janela em volta do jogador
          resources :blocos, only: [:index], controller: 'mapa_blocos'
          member do
            get :background          # serve o blob do fundo (Active Storage) p/ <img>, autz por sig
            get :land_mask           # silhueta de terra importada (Inkarnate), mesma autz por sig
            get :regions             # regiões COM dmNotes — só quem escreve no mapa; nunca transmitido
            # VARIANTES do mapa (o que cada mesa fez). `promote` traz a variante
            # para o original; `reset` devolve a mesa ao estado de fábrica.
            get :variants
            post 'variants/:schedule_id/promote', action: :promote_variant, as: :promote_variant
            post 'variants/:schedule_id/reset', action: :reset_variant, as: :reset_variant
            patch :thumbnail         # persiste a miniatura derivada (sem tocar updated_at)
            post :duplicate
            post :move_token
            # Deslocamento FORÇADO por regra (empurrão/puxão). Endpoint próprio
            # porque a autorização é OUTRA: quem move é o ATOR DO TURNO, não o
            # dono do token — e misturar isso no move_token abriria a porta de lá.
            post :force_move_token
            post :mutate_tokens
            # O COMPANHEIRO no mapa e o MONTAR do jogador (04/10): endpoints estreitos — o dono do personagem põe/tira o
            # token do companheiro da ficha dele e muda só os campos da montaria do próprio token (`MapCompanionTokens`).
            post :companion_token
            post :mount_token
            post :launch_projectile
            post :resolve_projectile
            post :pick_up_projectile
          end
          collection do
            post :import_legacy
            get :public, to: 'battle_maps#public_index'  # vitrine da página pública (qualquer jogador)
          end
        end
        resources :battle_map_templates, only: [:index], param: :slug do
          member do
            post :instantiate
          end
        end
      end

      namespace :public do
        resources :characters, only: [:index, :show]
        resources :groups, only: [:index, :show]
        resources :schedules, only: [:index, :show]
        resources :races, only: [:index, :show]
        resources :sub_races, only: [:index, :show]
        resources :klasses, only: [:index, :show] do
          member do
            get :levels
            get :subclasses
          end
        end
        resources :sub_klasses, only: [:index, :show] do
          member do
            get :levels
            get :always_prepared_spells
          end
        end
        resources :spells, only: [:index, :show]
        resources :race_rules, only: [:index, :show]
        resources :traits, only: [:index]
        # Catálogo de proficiências (fase 1: só idioma semeado). O front deve
        # consumir daqui em vez de manter lista própria — eram TRÊS rivais.
        resources :proficiencies, only: [:index]
        post 'race_rules/apply', to: 'race_rules#apply'
        resources :class_rules, only: [:index, :show]
        post 'class_rules/apply', to: 'class_rules#apply'
        # Kit 1.PoC: catálogos canônicos de escolhas de classe (YAML).
        # Ex.: GET /api/v1/public/class_choices/metamagic
        resources :class_choices, only: [:show], constraints: { id: /[a-z_][a-z0-9_]*/ }
        resources :magic_items, only: [:index, :show]
        resources :companion_templates, only: [:index, :show] do
          member { get :token_image }
        end
        resources :monsters, only: [:index, :show]
        resources :backgrounds, only: [:index, :show]
        post 'backgrounds/apply', to: 'backgrounds#apply'
        resources :alignments, only: [:index, :show]
        resources :wiki_sections, only: [:index]
        # O TEXTO da wiki. Leitura aberta como a sidebar: o lore já aparecia
        # para visitante deslogado quando vinha hardcoded do front.
        resources :wiki_articles, only: [:index]
        resources :feats, only: [:index, :show]
        resources :skills, only: [:index, :show]
        resources :saving_throws, only: [:index, :show]
        # Centralizar em EquipmentController
        get 'equipment_categories/:id', to: 'equipment#categories'
        get 'equipment/:id', to: 'equipment#show'
        get 'weapon_properties/:id', to: 'equipment#weapon_properties'
        get 'equipment_catalog_snapshot', to: 'equipment#equipment_catalog_snapshot'
        get 'equipment_list/:category', to: 'equipment#equipment_list'
        get 'equipment_profile', to: 'equipment#profile'
        get 'starting_equipment', to: 'equipment#starting_equipment'
        resources :date_dimensions, only: [:index]
      end

      # Ferramentas de DESENVOLVIMENTO do jogo da vila (L0.3): criar o relógio de um grupo e avançá-lo de propósito; e
      # (L1.2) gravar os blocos do mapa da vila. Não existem em produção.
      unless Rails.env.production?
        namespace :dev do
          resources :mundos, only: [:create] do
            member { post :avancar }
          end
          # o mapa em blocos (L1.2): o protótipo envia o mundo gerado; um bloco muda de propósito
          put 'battle_maps/:battle_map_id/blocos', to: 'mapa_blocos#update_all'
          patch 'battle_maps/:battle_map_id/blocos/:bc/:bl', to: 'mapa_blocos#update'
        end
      end
    end
  end


  # Catch-all p/ rotas de API desconhecidas → 404 JSON. Exclui /rails/* para
  # NÃO sombrear as rotas de engine do Active Storage (blobs/disk, ex.: capas de
  # grupo e anexos de bug report), que são anexadas DEPOIS das rotas do app e,
  # sem esta constraint, perdem a prioridade para o catch-all (o request cai em
  # application#not_found e a imagem 404a). Ver /rails/active_storage/blobs/*.
  get '/*a', to: 'application#not_found', constraints: ->(req) { !req.path.start_with?('/rails/') }
end
