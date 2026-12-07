-- BRTibia - caminho entre andares para o editor de cavebot.
-- Usa o g_map.findPath do cliente (que anda pelo minimapa completo, inclusive fora da tela) em
-- cada andar e as passagens do mapa (dados.lua) para trocar de andar ou passar por portas.

CAMINHO = {}

local porAndar      -- [z] = lista de passagens
local porPosicao    -- ['x,y,z'] = passagem
local COMPLEXIDADE = 60000

local DIRECAO = {N = {0, -1}, S = {0, 1}, E = {1, 0}, W = {-1, 0}}
CAMINHO.SOBE = {N = true, S = true, E = true, W = true, L = true, R = true}
CAMINHO.DESCE = {D = true, G = true}
CAMINHO.USAR = {L = true, R = true, G = true}   -- precisa usar item (borda branca)

local function chave(x, y, z) return x .. ',' .. y .. ',' .. z end
function CAMINHO.chave(p) return chave(p.x, p.y, p.z) end
function CAMINHO.dist(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end
local dist = CAMINHO.dist

-- onde o personagem chega depois de passar
local function destino(p)
    local t = p.t
    if t == 'T' then return {x = p.dx, y = p.dy, z = p.dz} end
    if t == 'D' or t == 'G' then
        local d = {x = p.x, y = p.y, z = p.z + 1}
        -- escada que desce cai em cima da rampa do andar de baixo: o servidor empurra para o lado
        local baixo = porPosicao[chave(d.x, d.y, d.z)]
        if t == 'D' and baixo and DIRECAO[baixo.t] then
            d.x = d.x - DIRECAO[baixo.t][1]
            d.y = d.y - DIRECAO[baixo.t][2]
        end
        return d
    end
    if DIRECAO[t] then return {x = p.x + DIRECAO[t][1], y = p.y + DIRECAO[t][2], z = p.z - 1} end
    if t == 'L' or t == 'R' then return {x = p.x, y = p.y + 1, z = p.z - 1} end
    if t == 'P' then return {x = p.x, y = p.y, z = p.z} end  -- porta: o lado certo e escolhido na busca
    return nil
end

function CAMINHO.carregar()
    if porAndar then return true end
    if not BRTCB_DADOS or not BRTCB_DADOS.passagens then return false end
    porAndar, porPosicao = {}, {}
    for linha in BRTCB_DADOS.passagens:gmatch('[^\n]+') do
        local x, y, z, t, dx, dy, dz = linha:match('^(%d+) (%d+) (%d+) (%u)%s*(%d*)%s*(%d*)%s*(%d*)')
        if x then
            local p = {x = tonumber(x), y = tonumber(y), z = tonumber(z), t = t,
                dx = tonumber(dx), dy = tonumber(dy), dz = tonumber(dz)}
            porAndar[p.z] = porAndar[p.z] or {}
            table.insert(porAndar[p.z], p)
            porPosicao[chave(p.x, p.y, p.z)] = p
        end
    end
    for _, lista in pairs(porAndar) do
        for _, p in ipairs(lista) do p.chega = destino(p) end
    end
    return true
end

function CAMINHO.passagemEm(pos)
    if not porPosicao then return nil end
    return porPosicao[chave(pos.x, pos.y, pos.z)]
end

-- passagens de um andar dentro de um retangulo (para desenhar)
function CAMINHO.passagensNaArea(z, x0, y0, x1, y1, limite)
    local r = {}
    for _, p in ipairs((porAndar and porAndar[z]) or {}) do
        if p.x >= x0 and p.x <= x1 and p.y >= y0 and p.y <= y1 then
            r[#r + 1] = p
            if #r >= limite then break end
        end
    end
    return r
end

-- passagem perto de "pos" que leva para o andar "zDestino" (usado ao gerar waypoints quando o risco troca de andar)
function CAMINHO.passagemParaAndar(pos, zDestino, raio, perto)
    local melhor, md
    for _, p in ipairs((porAndar and porAndar[pos.z]) or {}) do
        if p.chega and p.chega.z == zDestino and p.t ~= 'P' then
            local d = dist(p, pos)
            if perto then d = d + dist(p.chega, perto) end
            if d <= raio * 2 and (not md or d < md) then melhor, md = p, d end
        end
    end
    return melhor
end

---------------------------------------------------------------- busca
local function caminhar(a, b)
    if a.x == b.x and a.y == b.y and a.z == b.z then return {} end
    if a.z ~= b.z then return nil end
    local ok, dirs, res = pcall(g_map.findPath, a, b, COMPLEXIDADE, 0)
    if ok and res == 0 and type(dirs) == 'table' then return dirs end
    return nil
end
CAMINHO.caminhar = caminhar

local VIZ = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}}

-- tenta chegar na passagem: as de andar chegam no proprio sqm; as de usar item e portas, no vizinho
local function chegarNaPassagem(de, p)
    if p.t == 'P' then
        for _, v in ipairs(VIZ) do
            local a = {x = p.x + v[1], y = p.y + v[2], z = p.z}
            local b = {x = p.x - v[1], y = p.y - v[2], z = p.z}
            local dirs = caminhar(de, a)
            if dirs then return dirs, a, b end
        end
        return nil
    elseif CAMINHO.USAR[p.t] then
        for _, v in ipairs(VIZ) do
            local a = {x = p.x + v[1], y = p.y + v[2], z = p.z}
            local dirs = caminhar(de, a)
            if dirs then return dirs, a, p.chega end
        end
        return nil
    end
    local dirs = caminhar(de, p)
    if dirs then return dirs, {x = p.x, y = p.y, z = p.z}, p.chega end
    return nil
end

local OFFSET = {
    [North] = {0, -1}, [East] = {1, 0}, [South] = {0, 1}, [West] = {-1, 0},
    [NorthEast] = {1, -1}, [SouthEast] = {1, 1}, [SouthWest] = {-1, 1}, [NorthWest] = {-1, -1},
}
-- transforma direcoes em posicoes (todos os sqm do caminho)
function CAMINHO.posicoes(de, dirs)
    local r, x, y = {}, de.x, de.y
    for _, d in ipairs(dirs) do
        local o = OFFSET[d]
        if o then x, y = x + o[1], y + o[2] r[#r + 1] = {x = x, y = y, z = de.z} end
    end
    return r
end

local function heur(p, alvo) return dist(p, alvo) + math.abs(p.z - alvo.z) * 25 end

-- Busca de "origem" ate qualquer sqm de "alvos" (lista, todos no mesmo andar). Roda aos poucos
-- (coroutine) para nao travar o cliente. callback(resultado ou nil, motivo)
-- resultado = {custo, trechos = {{tipo='andar', de=pos, sqm={...}}, {tipo='passagem', p=passagem, de=pos, chega=pos}}}
local eventos = {}   -- [dono] = evento da busca em andamento (editor e cavebot buscam sem um cancelar o outro)
function CAMINHO.buscar(origem, alvos, callback, opcoes)
    opcoes = opcoes or {}
    local dono = opcoes.dono or 'editor'
    if not CAMINHO.carregar() then return callback(nil, 'sem dados do mapa') end
    local alvoZ = alvos[1].z
    local alvoRef = alvos[1]
    local co = coroutine.create(function()
        local aberto = {{pos = origem, g = 0, trechos = {}}}
        local usadas = {}
        local melhor
        local expandidos = 0
        local chamadas = 0
        local function pausa()
            chamadas = chamadas + 1
            if chamadas % 3 == 0 then coroutine.yield() end
        end
        while #aberto > 0 and expandidos < (opcoes.maxExpandir or 70) do
            table.sort(aberto, function(a, b) return a.g + heur(a.pos, alvoRef) < b.g + heur(b.pos, alvoRef) end)
            local n = table.remove(aberto, 1)
            if melhor and n.g + heur(n.pos, alvoRef) >= melhor.custo then break end
            expandidos = expandidos + 1
            if n.pos.z == alvoZ and dist(n.pos, alvoRef) <= 200 then
                for _, alvo in ipairs(alvos) do
                    local dirs = caminhar(n.pos, alvo)
                    pausa()
                    if dirs then
                        local custo = n.g + #dirs
                        if not melhor or custo < melhor.custo then
                            local t = {}
                            for _, x in ipairs(n.trechos) do t[#t + 1] = x end
                            t[#t + 1] = {tipo = 'andar', de = n.pos, sqm = CAMINHO.posicoes(n.pos, dirs)}
                            melhor = {custo = custo, trechos = t, fim = alvo}
                        end
                        break
                    end
                end
            end
            -- passagens deste andar que ajudam a chegar
            local cands = {}
            local dn = dist(n.pos, alvoRef)
            for _, p in ipairs(porAndar[n.pos.z] or {}) do
                if p.chega and not usadas[p] and not (opcoes.evitar and opcoes.evitar[p.t]) then
                    local d = dist(n.pos, p)
                    if d <= 160 and (p.t ~= 'P' or d <= 60 or dist(p, alvoRef) <= 40) then
                        local s = d + heur(p.chega, alvoRef)
                        -- so vale se aproxima do alvo (ou troca para o andar certo)
                        if s <= dn + math.abs(n.pos.z - alvoZ) * 25 + 120 then
                            cands[#cands + 1] = {p = p, s = s}
                        end
                    end
                end
            end
            table.sort(cands, function(a, b) return a.s < b.s end)
            local tentadas, escolhidas = 0, {}
            for _, c in ipairs(cands) do
                if tentadas >= 14 then break end
                local p = c.p
                local repetida = false
                for _, e in ipairs(escolhidas) do
                    if p.t ~= 'P' and p.t ~= 'T' and e.t == p.t and dist(e, p) <= 4 and e.z == p.z then repetida = true break end
                end
                if not repetida then
                    escolhidas[#escolhidas + 1] = p
                    usadas[p] = true
                    tentadas = tentadas + 1
                    local dirs, chegaEm, sai = chegarNaPassagem(n.pos, p)
                    pausa()
                    if dirs and sai then
                        local t = {}
                        for _, x in ipairs(n.trechos) do t[#t + 1] = x end
                        if #dirs > 0 then t[#t + 1] = {tipo = 'andar', de = n.pos, sqm = CAMINHO.posicoes(n.pos, dirs)} end
                        t[#t + 1] = {tipo = 'passagem', p = p, de = chegaEm, chega = sai}
                        aberto[#aberto + 1] = {pos = sai, g = n.g + #dirs + (p.t == 'P' and 4 or 15), trechos = t}
                    end
                end
            end
        end
        return melhor
    end)
    local function passo()
        if coroutine.status(co) == 'dead' then return end
        local t0 = g_clock.millis()
        local ok, res
        repeat
            ok, res = coroutine.resume(co)
        until not ok or coroutine.status(co) == 'dead' or g_clock.millis() - t0 > 25
        if not ok then
            g_logger.warning('[brt_cavebot] erro no caminho: ' .. tostring(res))
            return callback(nil, 'erro')
        end
        if coroutine.status(co) == 'dead' then
            if res then return callback(res) end
            return callback(nil, 'sem caminho')
        end
        eventos[dono] = scheduleEvent(passo, 1)
    end
    CAMINHO.cancelar(dono)
    eventos[dono] = scheduleEvent(passo, 1)
end

-- cancela a busca de um dono ('editor' por padrao; o cavebot do Assistente usa 'cave')
function CAMINHO.cancelar(dono)
    dono = dono or 'editor'
    if eventos[dono] then removeEvent(eventos[dono]) eventos[dono] = nil end
end

function CAMINHO.cancelarTudo()
    for d, ev in pairs(eventos) do removeEvent(ev) eventos[d] = nil end
end

-- sqm onde da para ficar perto de um NPC (o NPC esta parado no sqm dele)
function CAMINHO.pertoDe(pos)
    local r = {}
    for raio = 1, 2 do
        for dx = -raio, raio do
            for dy = -raio, raio do
                if math.max(math.abs(dx), math.abs(dy)) == raio then
                    r[#r + 1] = {x = pos.x + dx, y = pos.y + dy, z = pos.z}
                end
            end
        end
    end
    return r
end
