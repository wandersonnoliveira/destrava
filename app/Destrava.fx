// Visual do Destrava. Cor, contraste, nitidez e cuidado com cena noturna num passo so. Nao usa profundidade.
#ifndef BUFFER_COLOR_SPACE
	#define BUFFER_COLOR_SPACE 0
#endif
uniform float Nitidez < ui_type = "slider"; ui_min = 0.0; ui_max = 1.0; ui_label = "Nitidez"; > = 0.4;
uniform float Cor < ui_type = "slider"; ui_min = -1.0; ui_max = 1.0; ui_label = "Cor"; > = 0.15;
uniform float Contraste < ui_type = "slider"; ui_min = -0.5; ui_max = 1.0; ui_label = "Contraste"; > = 0.2;
uniform float Sombras < ui_type = "slider"; ui_min = -0.5; ui_max = 1.0; ui_label = "Clarear sombras"; > = 0.0;
uniform float Temperatura < ui_type = "slider"; ui_min = -1.0; ui_max = 1.0; ui_label = "Temperatura (frio / quente)"; > = 0.0;
uniform float Vinheta < ui_type = "slider"; ui_min = 0.0; ui_max = 1.0; ui_label = "Bordas escuras"; > = 0.0;
uniform float Noite < ui_type = "slider"; ui_min = 0.0; ui_max = 1.0; ui_label = "Cuidado com a noite"; ui_tooltip = "Em cena escura o contraste diminui sozinho e o preto nao engole os detalhes."; > = 0.8;
uniform float Quadro < source = "frametime"; >;

texture TelaTex : COLOR;
sampler Tela { Texture = TelaTex; };
texture DestravaLuz { Width = 128; Height = 128; Format = R16F; MipLevels = 8; };
sampler Luz { Texture = DestravaLuz; };
texture DestravaMedia { Format = R16F; };
sampler Media { Texture = DestravaMedia; MinFilter = POINT; MagFilter = POINT; };
texture DestravaAntes { Format = R16F; };
sampler Antes { Texture = DestravaAntes; MinFilter = POINT; MagFilter = POINT; };

static const float3 PESO = float3(0.2126, 0.7152, 0.0722);

void TelaVS(in uint id : SV_VertexID, out float4 pos : SV_Position, out float2 uv : TEXCOORD)
{
	uv.x = (id == 2) ? 2.0 : 0.0;
	uv.y = (id == 1) ? 2.0 : 0.0;
	pos = float4(uv * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
}
float LuzPS(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return dot(tex2D(Tela, uv).rgb, PESO); }
// media da tela, mudando devagar: entrar numa caverna nao pisca
float MediaPS(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
	float agora = tex2Dlod(Luz, float4(0.5, 0.5, 0.0, 7.0)).x;
	float antes = tex2Dlod(Antes, float4(0.5, 0.5, 0.0, 0.0)).x;
	return lerp(antes, agora, saturate(Quadro * 0.0015));
}
float GuardaPS(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return tex2Dlod(Media, float4(0.5, 0.5, 0.0, 0.0)).x; }

float3 VisualPS(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
	float3 c = tex2D(Tela, uv).rgb;
#if BUFFER_COLOR_SPACE > 1
	return c;   // tela em HDR: nao mexe
#else
	float2 p = float2(BUFFER_RCP_WIDTH, BUFFER_RCP_HEIGHT);
	// nitidez que se adapta: forte em textura, fraca em borda que ja e dura
	float3 n = tex2D(Tela, uv + float2(0.0, -p.y)).rgb, s = tex2D(Tela, uv + float2(0.0, p.y)).rgb;
	float3 o = tex2D(Tela, uv + float2(-p.x, 0.0)).rgb, l = tex2D(Tela, uv + float2(p.x, 0.0)).rgb;
	float3 mn = min(c, min(min(n, s), min(o, l))), mx = max(c, max(max(n, s), max(o, l)));
	float3 folga = sqrt(saturate(min(mn, 1.0 - mx) / max(mx, 0.0001)));
	float3 w = folga * -lerp(0.09, 0.19, Nitidez);
	c = lerp(c, saturate(((n + s + o + l) * w + c) / (1.0 + 4.0 * w)), saturate(Nitidez * 2.0));

	float media = tex2Dlod(Media, float4(0.5, 0.5, 0.0, 0.0)).x;
	float escuro = (1.0 - smoothstep(0.05, 0.20, media)) * Noite;

	c *= lerp(float3(1.0, 1.0, 1.0), float3(1.06, 1.005, 0.92), Temperatura);
	c = saturate(c);
	float y = dot(c, PESO);
	// sombras: mexe so na parte escura, sem lavar o preto total
	float alvo = Sombras + escuro * 0.18;
	float ganho = 1.0 + alvo * 1.1 * exp(-y * 7.0) * smoothstep(0.0, 0.025, y);
	c = saturate(c * ganho);
	// contraste em S, preso no meio; quase some em cena noturna
	float ct = Contraste * (1.0 - 0.75 * escuro);
	float3 curva = c * c * (3.0 - 2.0 * c);
	c = (ct >= 0.0) ? lerp(c, curva, ct) : lerp(c, sqrt(saturate(c)) * 0.75 + 0.1, -ct * 0.6);
	// cor: levanta mais o que esta apagado e segura o que ja e vivo (pele e ceu nao estouram)
	y = dot(c, PESO);
	float viva = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
	float forca = (Cor >= 0.0) ? 1.0 + Cor * (1.0 - viva) * 1.1 : 1.0 + Cor;
	c = saturate(lerp(float3(y, y, y), c, forca));
	// bordas
	float2 b = (uv - 0.5) * float2(1.0, BUFFER_HEIGHT * BUFFER_RCP_WIDTH) * 1.35;
	c *= 1.0 - Vinheta * (1.0 - 0.6 * escuro) * smoothstep(0.12, 0.75, dot(b, b)) * 0.75;
	// grao minimo contra faixas no ceu
	c += (frac(52.9829189 * frac(dot(pos.xy, float2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
	return c;
#endif
}

technique Destrava < ui_label = "Destrava"; ui_tooltip = "Visual aplicado pelo Destrava."; >
{
	pass { VertexShader = TelaVS; PixelShader = LuzPS; RenderTarget = DestravaLuz; }
	pass { VertexShader = TelaVS; PixelShader = MediaPS; RenderTarget = DestravaMedia; }
	pass { VertexShader = TelaVS; PixelShader = GuardaPS; RenderTarget = DestravaAntes; }
	pass { VertexShader = TelaVS; PixelShader = VisualPS; }
}
