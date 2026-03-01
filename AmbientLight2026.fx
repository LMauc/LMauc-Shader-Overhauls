#include "ReShade.fxh"

// ============================================================
// UNIFORMS
// ============================================================
uniform bool AL_Adaptation <
    ui_tooltip = "Activates adaptation algorithm";
> = true;

uniform float alAdapt <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 4.0;
    ui_tooltip = "Intensity of AL correction for bright light";
> = 1.5;

uniform float alAdaptBaseMult <
    ui_type = "slider";
    ui_min = 0; ui_max = 4;
    ui_tooltip = "Multiplier for adaption applied to the original image";
> = 1;

uniform int alAdaptBaseBlackLvL <
    ui_type = "slider";
    ui_min = 0; ui_max = 4;
    ui_tooltip = "Distinction level of black and white";
> = 4;

uniform float alAdaptSpeedUp <
    ui_type = "slider";
    ui_min = 0.001; ui_max = 0.05;
    ui_tooltip = "Speed of adaptation to bright light";
> = 0.01;

uniform float alAdaptSpeedDown <
    ui_type = "slider";
    ui_min = 0.001; ui_max = 0.05;
    ui_tooltip = "Speed of adaptation to dark";
> = 0.005;

uniform float alBloom <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 3.0;
    ui_tooltip = "Bloom intensity";
> = 0.2;

uniform float alBloomBlur <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 3.0;
    ui_tooltip = "Bloom blur intensity";
> = 0.6;

uniform float alBloomBlurCoreKill <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 2.0;
    ui_tooltip = "Removes bloom blur from the light source core";
> = 1.0;

// ============================================================
// MACROS
// ============================================================
#define GEMFX_PIXEL_SIZE (ReShade::PixelSize * 24.0f)
#define DEFINE_SAMPLER(name, tex) sampler name {Texture = tex;}

// ============================================================
// INTERNAL BUFFERS
// ============================================================
texture alInTex
{
    Width  = BUFFER_WIDTH  / 16;
    Height = BUFFER_HEIGHT / 16;
    Format = RGBA32F;
};

texture alOutTex
{
    Width  = BUFFER_WIDTH  / 16;
    Height = BUFFER_HEIGHT / 16;
    Format = RGBA32F;
};

texture detectLowPrevTex
{
    Width  = 1;
    Height = 1;
    Format = RGBA32F;
};

texture detectLowTex
{
    Width  = 1;
    Height = 1;
    Format = RGBA32F;
};

DEFINE_SAMPLER(alInColor,  alInTex);
DEFINE_SAMPLER(alOutColor, alOutTex);
DEFINE_SAMPLER(detectLowPrevColor, detectLowPrevTex);
DEFINE_SAMPLER(detectLowColor, detectLowTex);

// ============================================================
// DETECT LOW
// ============================================================

float4 PS_CopyDetectLow(float4 vpos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return tex2D(detectLowColor, uv);
}

void PS_AL_DetectLow(float4 vpos : SV_Position, float2 uv : TEXCOORD, out float4 x : SV_Target)
{
    float4 base = tex2D(ReShade::BackBuffer, uv);
    float4 prevBase = tex2D(detectLowPrevColor, uv);
    float adapt = (base > prevBase) ? alAdaptSpeedUp : alAdaptSpeedDown;
    float3 smoothRGB = lerp(prevBase.rgb, base.rgb, adapt);
    float smoothA = lerp(prevBase.a, base.a, adapt);
    x = float4(smoothRGB, smoothA);
}

// ============================================================
// DETECT HIGH
// ============================================================
void PS_AL_DetectHigh(float4 vpos : SV_Position, float2 uv : TEXCOORD, out float4 x : SV_Target)
{
    float4 base = tex2D(ReShade::BackBuffer, uv);
    x.rgb = base.rgb;
    x.a = base.a;
}

float3 AL_Blur(sampler2D tex, float2 uv, float2 dir)
{
    const float weights[5] = {0.200, 0.200, 0.150, 0.02, 0.002};
    float3 color = tex2D(tex, uv).rgb * weights[0];
    for (int i = 0; i < 4; i++)
    {
        float w = weights[i + 1];
        float2 off = dir * (i + 1);
        color += tex2D(tex, uv + off).rgb * w;
        color += tex2D(tex, uv - off).rgb * w;
    }
    return color;
}

void PS_AL_HGB(float4 vpos : SV_Position, float2 uv : TEXCOORD, out float4 x : SV_Target)
{
    float2 dir = float2(GEMFX_PIXEL_SIZE.x, 0.0);
    x = float4(AL_Blur(alInColor, uv, dir), 1.0);
}

void PS_AL_VGB(float4 vpos : SV_Position, float2 uv : TEXCOORD, out float4 x : SV_Target)
{
    float2 dir = float2(0.0, GEMFX_PIXEL_SIZE.y);
    x = float4(AL_Blur(alOutColor, uv, dir), 1.0);
}

// ============================================================
// EFFECTS
// ============================================================

float4 PS_AL_Magic(float4 vpos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 base = tex2D(ReShade::BackBuffer, uv);
    float baseEnergy = (base.r + base.g + base.b) * 0.333333f;
    float4 bloom = tex2D(alInColor, uv);
    float bloomEnergy = (bloom.r + bloom.g + bloom.b) * 0.333333f;

    // ============================================================
    // CORE KILL
    // ============================================================
    float bloomCoreFactor = 1.0f - baseEnergy * alBloomBlurCoreKill;

    // ============================================================
    // CHROMATIC BLOOM
    // ============================================================
    float3 haloRGB = bloom.rgb * alBloom * bloomEnergy;
    float3 blurRGB = bloom.rgb * alBloomBlur * bloomCoreFactor;
    float3 bloomRGB = haloRGB + blurRGB;

    // ============================================================
    // ADAPTATION
    // ============================================================
    float adapt = 0.0f;
    if (AL_Adaptation)
    {
        float4 adaptation = tex2D(detectLowColor, uv);
        float adaptationEnergy = (adaptation.r + adaptation.g + adaptation.b) * 0.333333f;
        adapt = adaptationEnergy * alAdapt;
        float blackAdjust = pow(abs(1.0f - baseEnergy), alAdaptBaseBlackLvL);
        float baseAtten = 1.0f / (1.0f + adapt * alAdaptBaseMult * blackAdjust);
        base.rgb *= baseAtten;
    }
    // No es posible eliminar, crea el Efecto LightAmbientSpace
    float blendAdapt = smoothstep(0.0f, 1.0f, 1.0f - adapt);
    // Cierre de Efecto LightAmbientSpace
    // ============================================================
    // COMPOSITION
    // ============================================================
    float3 finalRGB = base.rgb + bloomRGB * blendAdapt;
    return float4(finalRGB, base.a);
    // Debug Blur
    //return tex2D(alOutColor, uv);
}

// ============================================================
// BLUR PASS
// ============================================================

#define PASS_AL_H(i) \
    pass AL_H##i \
    { \
        VertexShader = PostProcessVS; \
        PixelShader  = PS_AL_HGB; \
        RenderTarget = alOutTex; \
    }

#define PASS_AL_V(i) \
    pass AL_V##i \
    { \
        VertexShader = PostProcessVS; \
        PixelShader  = PS_AL_VGB; \
        RenderTarget = alInTex; \
    }

// ============================================================
// TECHNIQUE
// ============================================================

technique AmbientLight2026
{
    pass AL_DetectLow_Copy
    {
        VertexShader = PostProcessVS;
        PixelShader  = PS_CopyDetectLow;
        RenderTarget = detectLowPrevTex;
    }

    pass AL_DetectLow
    {
        VertexShader = PostProcessVS;
        PixelShader  = PS_AL_DetectLow;
        RenderTarget = detectLowTex;
    }

    pass AL_DetectHigh
    {
        VertexShader = PostProcessVS;
        PixelShader  = PS_AL_DetectHigh;
        RenderTarget = alInTex;
    }

    PASS_AL_H(1) PASS_AL_V(1)
    PASS_AL_H(2) PASS_AL_V(2)
    PASS_AL_H(3) PASS_AL_V(3)
    PASS_AL_H(4) PASS_AL_V(4)

    pass AL_Magic
    {
        VertexShader = PostProcessVS;
        PixelShader  = PS_AL_Magic;
    }
}
