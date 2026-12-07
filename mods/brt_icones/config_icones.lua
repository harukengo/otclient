-- =====================================================================================
--  BRTibia - Icones de tela com hotkeys (uso pessoal)  -  ARQUIVO DE CONFIGURACAO
--  Edite a vontade. Depois de salvar: Ctrl+Shift+R no cliente (recarrega os mods) ou
--  feche e abra o cliente.
--
--  Campos de cada icone:
--    nome  = texto do tooltip
--    tecla = hotkey ('Alt+1', 'Ctrl+Shift+3', 'F5'...). '' = sem hotkey (so clique)
--    tipo  = o que o icone faz:
--       'magia'      -> fala as palavras (campo palavras)
--       'usar'       -> usa o item (comida, abrir algo)            [item]
--       'emsi'       -> usa o item em voce (potion, UH)            [item]
--       'noalvo'     -> usa o item no alvo atacado (SD, paralyze)  [item]
--                       sem alvo: abre a mira para voce clicar
--       'nocursor'   -> hotkey: usa o item no piso sob o mouse (MW, WG, rope, shovel)
--                       clique no icone: abre a mira
--       'mira'       -> sempre abre a mira (escolhe onde usar)      [item]
--       'equipar'    -> poe o item no slot (anel/amuleto)           [item]
--       'noamigo'    -> usa o item no amigo definido (UH no amigo)  [item]
--       'sioamigo'   -> exura sio no amigo definido
--       'acao'       -> acoes do cliente (campo acao): veja a lista abaixo
--       'modo'       -> LIGA/DESLIGA algo que fica rodando (campo modo); icone fica verde
--    item  = id do item (o icone mostra a imagem e a quantidade que voce carrega)
--    slot  = so para 'equipar': 'anel' (padrao) ou 'amuleto'
--    texto = letras dentro do icone quando nao ha item (ate 5 letras)
--    rotulo= nome curto escrito embaixo do icone (ate ~10 letras)
--
--
--  LIGA/DESLIGA (como os icones do bot no OTCv8): icone com o campo auto = {...} vira um
--  liga/desliga. Clique (ou a hotkey) liga: o icone fica VERDE e passa a agir sozinho enquanto
--  estiver ligado. Clique de novo desliga (VERMELHO). Clique direito no icone: usar uma vez,
--  mudar a porcentagem, etc. O que fica ligado e salvo por personagem.
--  Icones sem auto continuam fazendo a acao uma vez por clique (proximo alvo, MW no mouse...).
--    auto = {quando = ...}:
--      'hp'         -> vida abaixo de abaixo=% (potion, UH, exura)
--      'mp'         -> mana abaixo de abaixo=%
--      'hpmp'       -> vida abaixo de hp=% OU mana abaixo de mp=% (spirit potion)
--      'sempre'     -> repete a cada intervalo= segundos (comida, luz, utura)
--      'semhaste'   -> quando estiver sem haste
--      'semshield'  -> quando estiver sem magic shield (utamo vita)
--      'veneno'     -> quando estiver envenenado (exana pox)
--      'paralisado' -> quando estiver paralisado
--      'monstros'   -> com minimo= monstros a ate raio= sqm (padrao 1) (exori, exori gran...)
--      'atacando'   -> enquanto estiver atacando (SD/paralyze no alvo, utito, protector)
--      'equipado'   -> mantem o anel/amuleto no slot
--      'amigo'      -> vida do amigo abaixo de abaixo=% (UH no amigo, exura sio)
--    intervalo = segundos minimos entre um uso e outro (opcional)
--    Magias de ataque e runas nao sao usadas em protection zone.
--
--  Acoes ('acao'):
--    proximo, anterior        -> proximo/anterior alvo do battle
--    proximoplayer            -> proximo PLAYER inimigo na tela (ignora party e guild verde)
--    definiramigo             -> amigo = player sob o mouse (ou o seu alvo, se clicar no icone)
--    parar                    -> para ataque e follow (Esc)
--    seguir                   -> segue (follow) o alvo atual
--    chase                    -> alterna perseguir / ficar parado
--    modo                     -> alterna ofensivo -> equilibrado -> defensivo
--    seguro                   -> liga/desliga modo seguro (secure mode / PvP)
--    exiva                    -> exiva no player atacado (ou no ultimo player atacado)
--    abrirbp, proximabp       -> abre a backpack principal / a proxima bp dentro da ultima aberta
--    definirlider             -> lider = player sob o mouse (ou quem voce segue)
--    mwfrente                 -> magic wall na frente do alvo (para onde ele esta virado) [item = runa]
--    trap                     -> cada uso poe uma magic wall num sqm livre em volta do alvo [item = runa]
--    usarsobmouse             -> usa o que esta sob o mouse (bueiro, escada, alavanca, porta)
--
--  Modos ('modo'):  (sempre comecam DESLIGADOS ao logar)
--    swapenergy, swapmight, swapssa -> HP abaixo de X% equipa o item; HP acima de Y% recoloca o
--                    anterior (energy ring sem anel anterior: tira). Clique direito no icone = X e Y.
--    ringswap, amuletswap -> versao antiga (valores fixos em ICONES_CONFIG)
--    pausacaca    -> pausa o cavebot e os alvos (a cura continua); de novo = volta como estava
--  acao refilagora -> o cavebot vai ao refil agora (compra e volta para a caca)
--    fullchase    -> mantem o modo perseguir sempre ligado
--    seguirlider  -> segue o lider quando voce nao esta atacando
--    voltarpos    -> grava a posicao ao ligar e volta para ela quando nao esta atacando
--    seguraralvo  -> se o alvo sai da tela, ataca de novo assim que ele aparece (Esc/Parar solta)
--    trocardinheiro -> troca as pilhas de 100 gold/platinum pela moeda maior
--    antipush     -> solta itens (gold, platinum...) no seu sqm para nao ser empurrado
--    flores       -> solta flores nos sqm em volta (direcoes escolhidas) para bloquear a passagem
--                    AntiPush e Flores: clique direito no icone = janela de configuracao
--                    (estilo, quando agir, itens, direcoes, tempo parado, BP)
--
--  Ligar/desligar cada icone, trocar a hotkey e o item: Assistente (Alt+B) > aba Icones.
--  Essas escolhas ficam salvas por personagem e valem por cima deste arquivo.
-- =====================================================================================

ICONES_CONFIG = {
    tamanho = 44,          -- tamanho de cada icone em pixels (28 a 60)
    espaco = 6,            -- espaco entre os icones em pixels (0 a 16)
    colunas = 3,           -- icones por linha
    rotulos = true,        -- nome curto embaixo de cada icone
    opacidade = 0.90,      -- fundo da barra (0 = transparente, 1 = solido)
    mostrarTecla = true,   -- escreve a hotkey no canto do icone
    teclaMostrarCaca = 'Alt+H',   -- mostra/esconde a barra de caca
    teclaMostrarWar  = 'Alt+W',   -- mostra/esconde a barra de war
    amigo = '',            -- nome do amigo para sio/UH (muda no jogo com 'Definir amigo')
    ringSwap   = {item = 3048, hp = 40, volta = 70},  -- might ring abaixo de 40%, volta acima de 70%
    amuletSwap = {item = 3081, hp = 40, volta = 70},  -- stone skin amulet (SSA)
}

-- ------------------------------------------------------------------ BARRA DE CACA
ICONES_CACA = {
    {nome = 'Comer (ham)',                  rotulo = 'Comer',    tecla = 'Alt+1', tipo = 'usar',  item = 3582, auto = {quando = 'sempre', intervalo = 90}},
    {nome = 'Health potion em si (strong)', rotulo = 'Vida',     tecla = 'Alt+2', tipo = 'emsi',  item = 236, auto = {quando = 'hp', abaixo = 70}},
    {nome = 'Mana potion em si (great)',    rotulo = 'Mana',     tecla = 'Alt+3', tipo = 'emsi',  item = 238, auto = {quando = 'mp', abaixo = 50}},
    {nome = 'Great spirit potion em si',    rotulo = 'Spirit',   tecla = 'Alt+4', tipo = 'emsi',  item = 7642, auto = {quando = 'hpmp', hp = 60, mp = 50}},
    {nome = 'Haste (utani hur)',            rotulo = 'Haste',    tecla = 'Alt+5', tipo = 'magia', palavras = 'utani hur',      texto = 'HUR', auto = {quando = 'semhaste'}},
    {nome = 'Strong haste (utani gran hur)',rotulo = 'S.Haste',  tecla = 'Alt+6', tipo = 'magia', palavras = 'utani gran hur', texto = 'GHUR', auto = {quando = 'semhaste'}},
    {nome = 'Cura (exura gran)',            rotulo = 'Cura',     tecla = 'Alt+7', tipo = 'magia', palavras = 'exura gran',     texto = 'CURA', auto = {quando = 'hp', abaixo = 80}},
    {nome = 'Proximo alvo do battle',       rotulo = 'Próx.',    tecla = 'Alt+8', tipo = 'acao',  acao = 'proximo',  texto = '>>'},
    {nome = 'Alvo anterior do battle',      rotulo = 'Anterior', tecla = 'Alt+9', tipo = 'acao',  acao = 'anterior', texto = '<<'},
    {nome = 'Parar ataque/follow',          rotulo = 'Parar',    tecla = 'Alt+0', tipo = 'acao',  acao = 'parar',    texto = 'STOP'},
    {nome = 'Rope no piso sob o mouse',     rotulo = 'Corda',    tecla = 'Alt+E', tipo = 'nocursor', item = 3003},
    {nome = 'Shovel no piso sob o mouse',   rotulo = 'Pá',       tecla = 'Alt+R', tipo = 'nocursor', item = 3457},
    {nome = 'Machete sob o mouse',          rotulo = 'Machete',  tecla = 'Alt+T', tipo = 'nocursor', item = 3308},
    {nome = 'Pick sob o mouse',             rotulo = 'Pick',     tecla = 'Alt+G', tipo = 'nocursor', item = 3456},
    {nome = 'Perseguir / ficar parado',     rotulo = 'Chase',    tecla = 'Alt+F', tipo = 'acao',  acao = 'chase',    texto = 'CHASE'},
    {nome = 'Perseguir SEMPRE (liga/desliga)', rotulo = 'FullChase', tecla = '', tipo = 'modo', modo = 'fullchase', texto = 'FULL'},
    {nome = 'Voltar para a posicao gravada (liga/desliga)', rotulo = 'Voltar pos', tecla = 'Alt+D', tipo = 'modo', modo = 'voltarpos', texto = 'POS'},
    {nome = 'Pausar cavebot e alvos (a cura continua) liga/desliga', rotulo = 'Pausa caca', tecla = '', tipo = 'modo', modo = 'pausacaca', texto = 'PAUSA'},
    {nome = 'Refil agora: o cavebot vai ao NPC, compra e volta para a caca', rotulo = 'Refil', tecla = '', tipo = 'acao', acao = 'refilagora', texto = 'REFIL'},
    {nome = 'Swap energy ring: equipa com vida baixa, tira quando volta (clique direito = %)', rotulo = 'Swap E-Ring', tecla = '', tipo = 'modo', modo = 'swapenergy', item = 3051},
    {nome = 'Abrir backpack principal',     rotulo = 'BP',       tecla = 'Alt+O', tipo = 'acao',  acao = 'abrirbp',   item = 2854},
    {nome = 'Abrir proxima backpack',       rotulo = 'Próxima',  tecla = 'Alt+P', tipo = 'acao',  acao = 'proximabp', item = 2869},
    {nome = 'Equipar life ring',            rotulo = 'Life ring',tecla = 'Alt+Z', tipo = 'equipar', item = 3052, auto = {quando = 'equipado'}},
    {nome = 'Curar veneno (exana pox)',     rotulo = 'Pox',      tecla = 'Alt+X', tipo = 'magia', palavras = 'exana pox',  texto = 'POX', auto = {quando = 'veneno'}},
    {nome = 'Magic shield (utamo vita)',    rotulo = 'M-Shield', tecla = 'Alt+C', tipo = 'magia', palavras = 'utamo vita', texto = 'UTAMO', auto = {quando = 'semshield'}},
    {nome = 'Avalanche sob o mouse',        rotulo = 'Avalanche',tecla = 'Alt+V', tipo = 'nocursor', item = 3161},
    {nome = 'Luz (utevo gran lux)',         rotulo = 'Luz',      tecla = '',      tipo = 'magia', palavras = 'utevo gran lux', texto = 'LUZ', auto = {quando = 'sempre', intervalo = 180}},
    -- knight (troque pelas magias da sua vocacao; veja a lista no Assistente: Alt+B > Magias).
    -- Use so palavras de magias que existem no servidor: uma magia que nao existe aparece apagada na barra.
    {nome = 'Exori (berserk)',              rotulo = 'Exori',    tecla = 'Alt+N', tipo = 'magia', palavras = 'exori',          texto = 'EXORI', auto = {quando = 'monstros', minimo = 1}},
    {nome = 'Exori gran (fierce berserk)',  rotulo = 'Exori G',  tecla = 'Alt+M', tipo = 'magia', palavras = 'exori gran',     texto = 'GRAN', auto = {quando = 'monstros', minimo = 2}},
    {nome = 'Exori mas (groundshaker)',     rotulo = 'Exori Mas',tecla = 'Alt+Y', tipo = 'magia', palavras = 'exori mas',      texto = 'MAS', auto = {quando = 'monstros', minimo = 3, raio = 3}},
    {nome = 'Exori gran ico (annihilation)',rotulo = 'Anni',     tecla = 'Alt+U', tipo = 'magia', palavras = 'exori gran ico', texto = 'ANNI', auto = {quando = 'atacando', intervalo = 4}},
    {nome = 'Blood rage (utito tempo)',     rotulo = 'Utito',    tecla = 'Alt+I', tipo = 'magia', palavras = 'utito tempo',    texto = 'UTITO', auto = {quando = 'atacando', intervalo = 10}},
    {nome = 'Protector (utamo tempo)',      rotulo = 'Protector',tecla = 'Alt+J', tipo = 'magia', palavras = 'utamo tempo',    texto = 'PROT', auto = {quando = 'atacando', intervalo = 13}},
    {nome = 'Cura knight (exura ico)',      rotulo = 'Exura Ico',tecla = 'Alt+K', tipo = 'magia', palavras = 'exura ico',      texto = 'ICO', auto = {quando = 'hp', abaixo = 60}},
    {nome = 'Usar sob o mouse (bueiro, escada, alavanca)', rotulo = 'Usar', tecla = 'Alt+A', tipo = 'acao', acao = 'usarsobmouse', texto = 'USAR'},
    {nome = 'Trocar dinheiro (100 gold -> platinum...) liga/desliga', rotulo = 'Troca $', tecla = '', tipo = 'modo', modo = 'trocardinheiro', item = 3035},
}

-- ------------------------------------------------------------------ BARRA DE WAR / PVP
ICONES_WAR = {
    {nome = 'SD no alvo',                   rotulo = 'SD',       tecla = 'Ctrl+1', tipo = 'noalvo',   item = 3155, auto = {quando = 'atacando'}},
    {nome = 'Paralyze no alvo',             rotulo = 'Paralyze', tecla = 'Ctrl+2', tipo = 'noalvo',   item = 3165, auto = {quando = 'atacando'}},
    {nome = 'Magic wall sob o mouse',       rotulo = 'MW',       tecla = 'Ctrl+3', tipo = 'nocursor', item = 3180},
    {nome = 'Wild growth sob o mouse',      rotulo = 'WG',       tecla = 'Ctrl+4', tipo = 'nocursor', item = 3156},
    {nome = 'UH em si',                     rotulo = 'UH',       tecla = 'Ctrl+5', tipo = 'emsi',     item = 3160, auto = {quando = 'hp', abaixo = 40}},
    {nome = 'UH no amigo',                  rotulo = 'UH amigo', tecla = 'Ctrl+6', tipo = 'noamigo',  item = 3160, auto = {quando = 'amigo', abaixo = 50}},
    {nome = 'Exura sio no amigo',           rotulo = 'Sio',      tecla = 'Ctrl+7', tipo = 'sioamigo', texto = 'SIO', auto = {quando = 'amigo', abaixo = 60}},
    {nome = 'Definir amigo (player sob o mouse)', rotulo = 'Amigo', tecla = 'Ctrl+8', tipo = 'acao', acao = 'definiramigo', texto = 'AMIGO'},
    {nome = 'Proximo player inimigo',       rotulo = 'Próx. PK', tecla = 'Ctrl+9', tipo = 'acao',     acao = 'proximoplayer', texto = 'PK>'},
    {nome = 'Seguir o alvo (follow)',       rotulo = 'Follow',   tecla = 'Ctrl+0', tipo = 'acao',     acao = 'seguir', texto = 'SEG'},
    {nome = 'Explosion no alvo',            rotulo = 'Explosion',tecla = 'Ctrl+Shift+1', tipo = 'noalvo',   item = 3200, auto = {quando = 'atacando'}},
    {nome = 'Puxar alvo (exeta res)',       rotulo = 'Exeta',    tecla = 'Ctrl+Shift+2', tipo = 'magia',    palavras = 'exeta res', texto = 'EXETA', auto = {quando = 'monstros', minimo = 2, intervalo = 4}},
    {nome = 'Magic shield (utamo vita)',    rotulo = 'M-Shield', tecla = 'Ctrl+Shift+3', tipo = 'magia',    palavras = 'utamo vita', texto = 'UTAMO', auto = {quando = 'semshield'}},
    {nome = 'Equipar energy ring',          rotulo = 'E-Ring',   tecla = 'Ctrl+Shift+4', tipo = 'equipar',  item = 3051, auto = {quando = 'equipado'}},
    {nome = 'Equipar might ring',           rotulo = 'Might',    tecla = 'Ctrl+Shift+5', tipo = 'equipar',  item = 3048, auto = {quando = 'equipado'}},
    {nome = 'Equipar stone skin amulet',    rotulo = 'SSA',      tecla = 'Ctrl+Shift+6', tipo = 'equipar',  item = 3081, slot = 'amuleto', auto = {quando = 'equipado'}},
    {nome = 'Destroy field sob o mouse',    rotulo = 'Destroy',  tecla = 'Ctrl+Shift+7', tipo = 'nocursor', item = 3148},
    {nome = 'Equipar time ring (fuga)',     rotulo = 'Time ring',tecla = 'Ctrl+Shift+8', tipo = 'equipar',  item = 3053, auto = {quando = 'equipado'}},
    {nome = 'Modo seguro (secure) liga/desliga', rotulo = 'Secure', tecla = 'Ctrl+Shift+9', tipo = 'acao', acao = 'seguro', texto = 'SAFE'},
    {nome = 'Modo ofensivo/equil./defensivo',    rotulo = 'Modo',   tecla = 'Ctrl+Shift+0', tipo = 'acao', acao = 'modo',   texto = 'MODO'},
    {nome = 'Ultimate health potion em si', rotulo = 'UHP',      tecla = 'Ctrl+Shift+A', tipo = 'emsi', item = 7643, auto = {quando = 'hp', abaixo = 50}},
    {nome = 'Protector (utamo tempo)',      rotulo = 'Protector',tecla = 'Ctrl+Shift+E', tipo = 'magia', palavras = 'utamo tempo', texto = 'PROT', auto = {quando = 'atacando', intervalo = 13}},
    {nome = 'Tirar paralyze (utani hur)',   rotulo = 'Anti-para',tecla = 'Ctrl+Shift+D', tipo = 'magia', palavras = 'utani hur',   texto = 'PARA', auto = {quando = 'paralisado'}},
    {nome = 'Swap might ring: equipa com vida baixa, tira quando volta (clique direito = %)', rotulo = 'Swap Might', tecla = 'Ctrl+Shift+Z', tipo = 'modo', modo = 'swapmight', item = 3048},
    {nome = 'Swap stone skin amulet: equipa com vida baixa, tira quando volta (clique direito = %)', rotulo = 'Swap SSA', tecla = 'Ctrl+Shift+G', tipo = 'modo', modo = 'swapssa', item = 3081},
    {nome = 'Swap energy ring: equipa com vida baixa, tira quando volta (clique direito = %)', rotulo = 'Swap E-Ring', tecla = 'Ctrl+Shift+V', tipo = 'modo', modo = 'swapenergy', item = 3051},
    {nome = 'Exiva no player atacado',      rotulo = 'Exiva',    tecla = 'Ctrl+Shift+X', tipo = 'acao', acao = 'exiva', texto = 'EXIVA'},
    {nome = 'Definir lider (player sob o mouse)', rotulo = 'Líder', tecla = 'Ctrl+Shift+K', tipo = 'acao', acao = 'definirlider', texto = 'LÍDER'},
    {nome = 'Seguir o lider (liga/desliga)', rotulo = 'Seg. Líder', tecla = 'Ctrl+Shift+L', tipo = 'modo', modo = 'seguirlider', texto = 'SEG.'},
    {nome = 'Subir (exani hur up)',         rotulo = 'Subir',    tecla = '', tipo = 'magia', palavras = 'exani hur "up',   texto = 'UP'},
    {nome = 'Descer (exani hur down)',      rotulo = 'Descer',   tecla = '', tipo = 'magia', palavras = 'exani hur "down', texto = 'DOWN'},
    {nome = 'Pausar cavebot e alvos (a cura continua) liga/desliga', rotulo = 'Pausa caca', tecla = 'Ctrl+Shift+P', tipo = 'modo', modo = 'pausacaca', texto = 'PAUSA'},
    {nome = 'Fire bomb no alvo',            rotulo = 'Bomb',     tecla = 'Ctrl+Shift+B', tipo = 'noalvo', item = 3192},
    {nome = 'Magic wall na frente do alvo', rotulo = 'On Face',  tecla = 'Ctrl+Shift+W', tipo = 'acao', acao = 'mwfrente', item = 3180},
    {nome = 'Trap: magic wall em volta do alvo', rotulo = 'Trap', tecla = 'Ctrl+Shift+Y', tipo = 'acao', acao = 'trap', item = 3180},
    {nome = 'Segurar alvo (ataca de novo quando volta) liga/desliga', rotulo = 'Hold', tecla = 'Ctrl+Shift+H', tipo = 'modo', modo = 'seguraralvo', texto = 'HOLD'},
    {nome = 'Equipar amulet of loss',       rotulo = 'AoL',      tecla = 'Ctrl+Shift+Q', tipo = 'equipar', item = 3057, slot = 'amuleto'},
    {nome = 'Equipar ring of healing',      rotulo = 'R.Heal',   tecla = 'Ctrl+Shift+N', tipo = 'equipar', item = 3098},
    {nome = 'Equipar dwarven ring',         rotulo = 'Dwarven',  tecla = '', tipo = 'equipar', item = 3097},
    {nome = 'Equipar platinum amulet',      rotulo = 'Platinum', tecla = '', tipo = 'equipar', item = 3055, slot = 'amuleto'},
    {nome = 'AntiPush: solta itens no seu sqm (liga/desliga; clique direito = configurar)', rotulo = 'AntiPush', tecla = '', tipo = 'modo', modo = 'antipush', item = 3031},
    {nome = 'Flores: bloqueia os sqm em volta (liga/desliga; clique direito = configurar)', rotulo = 'Flores',  tecla = '', tipo = 'modo', modo = 'flores', item = 2981},
}
