-- BRTibia Assistente - perfil por vocacao para o botao Cacar
-- Monta cura (magias e potions), ataque nos alvos no elemento que mais fere os monstros da caca
-- (h.el, gerado dos monstros do servidor) e os supplies que o NPC de refil da caca vende.
-- So usa magias e runas que existem no servidor (magias.lua e data/spells/spells.xml).

PERFIL = {}

local NOMES_VOC = {k = 'Knight', p = 'Paladin', s = 'Sorcerer', d = 'Druid'}
PERFIL.NOMES_VOC = NOMES_VOC

-- elemento e jeito de cada magia de ataque: alvo = num monstro (alcance da magia), volta = em volta do personagem
local MAGIAS_ATK = {
    ['exori flam'] = {'fire', 'alvo'}, ['exori vis'] = {'energy', 'alvo'}, ['exori frigo'] = {'ice', 'alvo'},
    ['exori tera'] = {'earth', 'alvo'}, ['exori mort'] = {'death', 'alvo'}, ['exori san'] = {'holy', 'alvo'},
    ['exori con'] = {'physical', 'alvo'}, ['exori hur'] = {'physical', 'alvo'}, ['exori ico'] = {'physical', 'alvo'},
    ['exori gran ico'] = {'physical', 'alvo'},
    ['exori'] = {'physical', 'volta', 1, 2}, ['exori gran'] = {'physical', 'volta', 1, 2}, ['exori mas'] = {'physical', 'volta', 2, 3},
    ['exevo mas san'] = {'holy', 'volta', 3, 3},
    ['exevo gran mas vis'] = {'energy', 'volta', 4, 4}, ['exevo gran mas flam'] = {'fire', 'volta', 4, 4},
    ['exevo gran mas frigo'] = {'ice', 'volta', 4, 4}, ['exevo gran mas tera'] = {'earth', 'volta', 4, 4},
}
-- runas de ataque do servidor (id do cliente): elemento, area?, level, magic level, forca relativa
local RUNAS = {
    {id = 3155, n = 'sudden death', el = 'death', area = false, lv = 45, ml = 15, forca = 3.0},
    {id = 3198, n = 'heavy magic missile', el = 'energy', area = false, lv = 25, ml = 3, forca = 1.0},
    {id = 3158, n = 'icicle', el = 'ice', area = false, lv = 28, ml = 3, forca = 1.2},
    {id = 3179, n = 'stalagmite', el = 'earth', area = false, lv = 24, ml = 3, forca = 1.0},
    {id = 3189, n = 'fireball', el = 'fire', area = false, lv = 27, ml = 3, forca = 1.2},
    {id = 3182, n = 'holy missile', el = 'holy', area = false, lv = 27, ml = 3, forca = 1.4, voc = 'p'},
    {id = 3191, n = 'great fireball', el = 'fire', area = true, lv = 30, ml = 3, forca = 1.0},
    {id = 3161, n = 'avalanche', el = 'ice', area = true, lv = 30, ml = 3, forca = 1.0},
    {id = 3175, n = 'stone shower', el = 'earth', area = true, lv = 28, ml = 3, forca = 1.0},
    {id = 3202, n = 'thunderstorm', el = 'energy', area = true, lv = 28, ml = 3, forca = 1.0},
    {id = 3200, n = 'explosion', el = 'physical', area = true, lv = 31, ml = 6, forca = 0.9},
}
PERFIL.RUNAS = RUNAS

local function mult(h, el)
    local v = h and type(h.el) == 'table' and tonumber(h.el[el])
    return v or 100
end
PERFIL.mult = mult

-- loja do NPC de refil da caca (mesmo nome, a mais perto da posicao do NPC)
function PERFIL.loja(h)
    if not h or not h.npc then return nil end
    local melhor, md
    for _, l in ipairs(BRT_LOJAS or {}) do
        if l.npc == h.npc and (not h.nz or l.z == h.nz or math.abs(l.z - h.nz) <= 1) then
            local d = math.max(math.abs(l.x - (h.nx or l.x)), math.abs(l.y - (h.ny or l.y))) + math.abs(l.z - (h.nz or l.z)) * 10
            if not md or d < md then melhor, md = l, d end
        end
    end
    return melhor
end

local function vende(loja, id) return loja == nil or (loja.vende and loja.vende[id] ~= nil) end

local function info()
    local player = g_game.getLocalPlayer()
    local lvl = player and player:getLevel() or 8
    local ml = player and player.getMagicLevel and player:getMagicLevel() or 0
    local mana = player and player:getMaxMana() or 0
    return lvl, ml, mana
end

local function magiaOk(w, voc, lvl)
    local m = magiaPorPalavras(w)
    return m and m.voc:find(voc, 1, true) and m.lv <= lvl and m or nil
end

local function alcance(w, padrao)
    local s = Spells and Spells.getSpellByWords and Spells.getSpellByWords(w)
    local r = s and tonumber(s.range)
    if r and r > 0 then return r end
    return padrao
end

-- regras de ataque (cfg.alvos.ataques) para a vocacao e a caca
function PERFIL.ataques(h, voc)
    local lvl, ml, mana = info()
    local r, resumo = {}, {}
    local manaMin = (voc == 's' or voc == 'd') and 45 or 30
    local function add(regra, txt) r[#r + 1] = regra resumo[#resumo + 1] = txt end
    -- 1) area em volta (varios monstros perto)
    local area
    for w, d in pairs(MAGIAS_ATK) do
        if d[2] == 'volta' then
            local m = magiaOk(w, voc, lvl)
            -- magia cara so com mana sobrando (UE de mago so com mana maxima grande)
            if m and mult(h, d[1]) >= 60 and m.mp <= mana * (voc == 'k' and 0.6 or 0.35) then
                local nota = mult(h, d[1]) * (1 + m.mp / 400)
                if not area or nota > area.nota then area = {w = w, m = m, d = d, nota = nota} end
            end
        end
    end
    if area then
        add({tipo = 'magia', w = area.w, nome = area.m.n, min = area.d[4], raio = area.d[3], ativo = true, manaMin = manaMin},
            string.format('%s com %d+ monstros perto', area.m.n, area.d[4]))
    end
    -- 2) runa de area (mago/paladino com magic level)
    if voc ~= 'k' then
        local ra
        for _, x in ipairs(RUNAS) do
            if x.area and lvl >= x.lv and ml >= x.ml and mult(h, x.el) >= 60 and (not ra or mult(h, x.el) * x.forca > mult(h, ra.el) * ra.forca) then ra = x end
        end
        if ra then
            add({tipo = 'runa', id = ra.id, nome = ra.n .. ' rune', min = 3, raio = 3, ativo = true}, string.format('runa %s com 3+ monstros', ra.n))
            PERFIL._runaArea = ra
        end
    end
    -- 3) magia no alvo (a que mais fere)
    local alvo
    for w, d in pairs(MAGIAS_ATK) do
        if d[2] == 'alvo' then
            local m = magiaOk(w, voc, lvl)
            if m and mult(h, d[1]) > 0 then
                local nota = mult(h, d[1]) * (1 + m.lv / 200)
                if not alvo or nota > alvo.nota then alvo = {w = w, m = m, d = d, nota = nota} end
            end
        end
    end
    if alvo then
        add({tipo = 'magia', w = alvo.w, nome = alvo.m.n, min = 1, raio = 7, alcance = alcance(alvo.w, voc == 'k' and 1 or 3), ativo = true, manaMin = manaMin},
            string.format('%s (%s, %d%% de dano)', alvo.m.n, alvo.d[1], mult(h, alvo.d[1])))
    end
    -- 4) runa no alvo (mago: SD ou missil do elemento)
    if voc == 's' or voc == 'd' or (voc == 'p' and ml >= 15) then
        local ru
        for _, x in ipairs(RUNAS) do
            if not x.area and (not x.voc or x.voc == voc) and lvl >= x.lv and ml >= x.ml and mult(h, x.el) > 0
                and (not ru or mult(h, x.el) * x.forca > mult(h, ru.el) * ru.forca) then ru = x end
        end
        if ru then
            add({tipo = 'runa', id = ru.id, nome = ru.n .. ' rune', min = 1, raio = 7, ativo = true}, string.format('runa %s no alvo', ru.n))
            PERFIL._runaAlvo = ru
        end
    end
    return r, resumo
end

-- supplies (cfg.cave.supplies): potions da vocacao/level e as runas do ataque, so o que o NPC da caca vende
function PERFIL.supplies(h, voc)
    local lvl, ml = info()
    local loja = PERFIL.loja(h)
    local s, resumo, faltou = {}, {}, {}
    local function add(id, min, max, nome)
        if vende(loja, id) then
            s[#s + 1] = {id = id, min = min, max = max}
            resumo[#resumo + 1] = string.format('%d %s', max, nome)
        else
            faltou[#faltou + 1] = nome
        end
    end
    local function pot(lista)
        for _, e in ipairs(lista) do if lvl >= e[1] then return e[2], e[3] end end
        return lista[#lista][2], lista[#lista][3]
    end
    if voc == 'k' then
        local id, n = pot({{130, 7643, 'ultimate health potion'}, {80, 239, 'great health potion'}, {50, 236, 'strong health potion'}, {0, 266, 'health potion'}})
        add(id, 30, 150, n)
        local id2, n2 = 268, 'mana potion'   -- servidor: knight so bebe a mana potion comum
        add(id2, 20, 100, n2)
    elseif voc == 'p' then
        if lvl >= 80 then add(7642, 40, 200, 'great spirit potion')
        else
            local id, n = pot({{50, 236, 'strong health potion'}, {0, 266, 'health potion'}})
            add(id, 25, 120, n)
            local id2, n2 = pot({{50, 237, 'strong mana potion'}, {0, 268, 'mana potion'}})
            add(id2, 25, 120, n2)
        end
    else
        local id, n = pot({{80, 238, 'great mana potion'}, {50, 237, 'strong mana potion'}, {0, 268, 'mana potion'}})
        add(id, 50, 250, n)
        add(266, 10, 30, 'health potion')
    end
    if PERFIL._runaAlvo then add(PERFIL._runaAlvo.id, 25, 150, PERFIL._runaAlvo.n .. ' rune') end
    if PERFIL._runaArea then add(PERFIL._runaArea.id, 20, 100, PERFIL._runaArea.n .. ' rune') end
    return s, resumo, faltou
end

-- aplica tudo no cfg (cura + ataque + supplies + modo do alvo). Retorna o texto do resumo.
function PERFIL.aplicar(h)
    if not cfg then return '' end
    local voc = cfg.voc or 'k'
    PERFIL._runaAlvo, PERFIL._runaArea = nil, nil
    montarPerfil(true)
    local atq, ra = PERFIL.ataques(h, voc)
    local sup, rs, faltou = PERFIL.supplies(h, voc)
    cfg.alvos.ataques = atq
    cfg.cave.supplies = sup
    if voc == 'k' then cfg.alvos.modo = 'perseguir'
    else cfg.alvos.modo, cfg.alvos.distancia = 'distancia', (voc == 'p' and 3 or 4) end
    salvarCfg()
    return PERFIL.resumo(voc, ra, rs, faltou)
end

-- so o texto (para mostrar antes de confirmar), sem mudar nada
function PERFIL.previa(h)
    if not cfg then return '' end
    local voc = cfg.voc or 'k'
    PERFIL._runaAlvo, PERFIL._runaArea = nil, nil
    local _, ra = PERFIL.ataques(h, voc)
    local _, rs, faltou = PERFIL.supplies(h, voc)
    PERFIL._runaAlvo, PERFIL._runaArea = nil, nil
    return PERFIL.resumo(voc, ra, rs, faltou)
end

function PERFIL.resumo(voc, ra, rs, faltou)
    local t = {}
    t[#t + 1] = 'Perfil ' .. (NOMES_VOC[voc] or '?') .. ' (vocacao escolhida na aba Cura):'
    t[#t + 1] = '  Ataque: ' .. (#ra > 0 and table.concat(ra, '; ') or 'so o ataque normal')
    t[#t + 1] = '  Compra: ' .. (#rs > 0 and table.concat(rs, ', ') or 'nada')
    if #faltou > 0 then t[#t + 1] = '  (o NPC desta caca nao vende: ' .. table.concat(faltou, ', ') .. ')' end
    if voc == 'p' then t[#t + 1] = '  Leve a sua municao: o NPC de refil nao vende (Roger vende nas cidades).' end
    t[#t + 1] = '  Cura: magias e potions recomendadas para o seu level.'
    return table.concat(t, '\n')
end

-- palpite da vocacao pela vida/mana maxima (knight ~0.4 de mana por vida, paladin ~1.4, mago 3+).
-- So quando os numeros sao confiaveis (o 8.60 corta vida/mana acima de 65535) e o level ja separa.
function PERFIL.palpiteVoc()
    local p = g_game.getLocalPlayer()
    if not p then return nil end
    local hp, mp, lv = p:getMaxHealth(), p:getMaxMana(), p:getLevel()
    if lv < 20 or hp <= 0 or mp <= 0 or hp >= 65000 or mp >= 65000 or p:getHealth() > hp or p:getMana() > mp then return nil end
    -- 8.60: level 8 = 185 vida / 35 mana; por level knight +15/+5, paladin +10/+15, mago +5/+30
    local r = mp / hp
    local n = lv - 8
    local esp = {k = (35 + 5 * n) / (185 + 15 * n), p = (35 + 15 * n) / (185 + 10 * n), m = (35 + 30 * n) / (185 + 5 * n)}
    local melhor, md
    for v, e in pairs(esp) do
        local d = math.abs(math.log(r / e))
        if not md or d < md then melhor, md = v, d end
    end
    return md and md < 0.5 and melhor or nil
end
