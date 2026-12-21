#version 150

// Trim detection adapted from Emissive Trims by Bluebird (CC BY 4.0)
// https://creativecommons.org/licenses/by/4.0/

#moj_import <fog.glsl>

uniform sampler2D Sampler0;

uniform vec4 ColorModulator;
uniform float FogStart;
uniform float FogEnd;
uniform vec4 FogColor;
uniform float GameTime;

// Pulse Trims runtime parameters
uniform vec4 pulseTiming;
uniform vec4 pulseSpatial;
uniform vec4 pulseShape;
uniform vec4 pulseDual;
uniform vec4 pulseEffects;
uniform vec4 pulseNoiseColor;
uniform vec4 pulseColor;

// Glow runtime parameters
uniform vec4 glowColor;
uniform vec4 glowAdjust;

in float vertexDistance;
in vec4 vertexColor;
in vec2 texCoord0;
in vec2 texCoord1;

out vec4 fragColor;

const float PI2 = 6.283185307;

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float asymWarp(float t, float r) {
    return t < r
        ? 0.5 * t / r
        : 0.5 + 0.5 * (t - r) / (1.0 - r);
}

// Waveform modes:
// 0 = sine
// 1 = triangle
// 2 = sawtooth
// 3 = square
// 4 = half-sine
// 5 = exponential
// 6 = gaussian

float waveformValue(
    float t,
    int mode,
    float expDecay,
    float gaussWidth,
    float squareDuty
) {
    if (mode == 1) {
        return 1.0 - abs(2.0 * t - 1.0);
    }

    if (mode == 2) {
        return t;
    }

    if (mode == 3) {
        return step(squareDuty, t);
    }

    if (mode == 4) {
        return max(0.0, sin(t * PI2));
    }

    if (mode == 5) {
        return exp(-t * expDecay);
    }

    if (mode == 6) {
        return exp(-pow((t - 0.5) * gaussWidth, 2.0));
    }

    return 0.5 + 0.5 * sin(t * PI2);
}

// Ripple modes:
// 0 = none
// 1 = horizontal
// 2 = radial
// 3 = diagonal
// 4 = anti-diagonal
// 5 = angular
// 6 = vertical

float rippleValue(int mode, vec2 uv) {
    if (mode == 0) {
        return 0.0;
    }

    if (mode == 1) {
        return uv.x;
    }

    if (mode == 2) {
        return length(uv - vec2(0.5));
    }

    if (mode == 3) {
        return uv.x + uv.y;
    }

    if (mode == 4) {
        return uv.x - uv.y;
    }

    if (mode == 5) {
        return atan(uv.y - 0.5, uv.x - 0.5) / PI2 + 0.5;
    }

    return uv.y;
}

vec3 applySaturation(vec3 rgb, float saturation) {
    if (saturation != 1.0) {
        float gray = dot(rgb, vec3(0.299, 0.587, 0.114));
        rgb = mix(vec3(gray), rgb, saturation);
    }

    return rgb;
}

vec3 applyHue(vec3 rgb, float hue) {
    if (hue != 0.0) {
        float ha = hue * 0.017453292;
        float c = cos(ha);
        float s = sin(ha);

        rgb *= mat3(
            vec3(
                0.299 + 0.701 * c + 0.168 * s,
                0.587 - 0.587 * c + 0.330 * s,
                0.114 - 0.114 * c - 0.497 * s
            ),
            vec3(
                0.299 - 0.299 * c - 0.328 * s,
                0.587 + 0.413 * c + 0.035 * s,
                0.114 - 0.114 * c + 0.292 * s
            ),
            vec3(
                0.299 - 0.300 * c + 1.250 * s,
                0.587 - 0.588 * c - 1.050 * s,
                0.114 + 0.886 * c - 0.203 * s
            )
        );
    }

    return rgb;
}

void main() {
    // shaderMode:
    // 0 = Pulse
    // 1 = Glow
    // 2 = Off

    int shaderMode = int(glowAdjust.w + 0.5);

    // Preserve the original vanilla rendering path.
    if (shaderMode == 2) {
        vec4 vanillaColor =
            texture(Sampler0, texCoord0)
            * vertexColor
            * ColorModulator;

        if (vanillaColor.a < 0.1) {
            discard;
        }

        fragColor = linear_fog(
            vanillaColor,
            vertexDistance,
            FogStart,
            FogEnd,
            FogColor
        );

        return;
    }

    vec4 color = texture(Sampler0, texCoord0);

    if (color.a < 0.1) {
        discard;
    }

    ivec2 texSize = textureSize(Sampler0, 0);
    vec2 texSizeF = vec2(texSize);

    bool isTrim =
        (texSize.x == 2048 || texSize.x == 1024)
        && mod(texSizeF.y, 1024.0) == 0.0;

    if (isTrim) {

        // ── Glow ──

        if (shaderMode == 1) {
            vec3 glowRgb =
                color.rgb * glowColor.rgb * glowColor.w;

            glowRgb = applySaturation(
                glowRgb,
                glowAdjust.x
            );

            glowRgb = applyHue(
                glowRgb,
                glowAdjust.y
            );

            float envLight = glowAdjust.z;

            if (envLight > 0.0) {
                float lightLevel = max(
                    max(vertexColor.r, vertexColor.g),
                    vertexColor.b
                );

                float envMod =
                    1.0 - envLight * (1.0 - lightLevel);

                glowRgb *= max(0.0, envMod);
            }

            color = vec4(glowRgb, color.a);
        }

        // ── Pulse ──

        else {
            float lightLevel = max(
                max(vertexColor.r, vertexColor.g),
                vertexColor.b
            );

            float time = GameTime;

            float jitter = pulseTiming.x;
            float speed = pulseTiming.y;
            float pulseCycles = pulseTiming.z;
            float pauseCycles = pulseTiming.w;

            // Count complete base cycles independently of spatial phase offsets.
            float baseCycle = time * speed / PI2;
            float cycleIndex = floor(baseCycle);
            float groupLength = pulseCycles + pauseCycles;

            float groupCycle = mod(cycleIndex, groupLength);
            float groupGate =
                groupCycle < pulseCycles ? 1.0 : 0.0;

            // Generate a stable, independent jitter offset for each texture texel.
            vec2 texelCoord =
                floor(texCoord0 * vec2(textureSize(Sampler0, 0)));

            float jitterSeed = hash(texelCoord);

            float j =
                jitter > 0.0 && abs(speed) > 0.0001
                ? (jitterSeed - 0.5) * jitter * PI2 / abs(speed)
                : 0.0;

            int rippleMode = int(pulseSpatial.x + 0.5);
            float ripple = pulseSpatial.y;
            float asymmetry = pulseSpatial.z;
            float chromaShift = pulseSpatial.w;

            float angle =
                (time + j) * speed
                + rippleValue(rippleMode, texCoord0) * ripple;

            float phase = fract(angle / PI2);

            float warped =
                abs(asymmetry - 0.5) < 0.001
                ? phase
                : asymWarp(phase, asymmetry);

            // Chroma shift and channel ratios.
            float chroma = chromaShift;

            float warpedG =
                chroma > 0.0
                ? fract(warped + chroma * pulseShape.x)
                : warped;

            float warpedB =
                chroma > 0.0
                ? fract(warped + chroma * pulseShape.y)
                : warped;

            // Waveform and curve.
            int waveform = int(pulseShape.z + 0.5);

            float curve = pulseShape.w;
            float expDecay = pulseDual.w;
            float gaussWidth = pulseEffects.x;
            float squareDuty = pulseEffects.y;

            float rawPulseR = waveformValue(
                warped,
                waveform,
                expDecay,
                gaussWidth,
                squareDuty
            );

            float rawPulseG =
                chroma > 0.0
                ? waveformValue(
                    warpedG,
                    waveform,
                    expDecay,
                    gaussWidth,
                    squareDuty
                )
                : rawPulseR;

            float rawPulseB =
                chroma > 0.0
                ? waveformValue(
                    warpedB,
                    waveform,
                    expDecay,
                    gaussWidth,
                    squareDuty
                )
                : rawPulseR;

            float pulseR = pow(rawPulseR, curve);
            float pulseG = pow(rawPulseG, curve);
            float pulseB = pow(rawPulseB, curve);

            // Dual waveform.
            float dualA = pulseDual.x;

            if (dualA > 0.0) {
                int dualWaveform =
                    int(pulseDual.z + 0.5);

                float dualValue = waveformValue(
                    (time + j) * pulseDual.y,
                    dualWaveform,
                    expDecay,
                    gaussWidth,
                    squareDuty
                );

                float dMod = 1.0 + dualA * dualValue;

                pulseR *= dMod;
                pulseG *= dMod;
                pulseB *= dMod;
            }

            // Environment light.
            float envLight = pulseEffects.z;

            float envMod =
                1.0 - envLight * (1.0 - lightLevel);

            pulseR *= max(0.0, envMod);
            pulseG *= max(0.0, envMod);
            pulseB *= max(0.0, envMod);

            // Noise.
            float pNoise = pulseEffects.w;

            if (pNoise > 0.0) {
                float noiseSpeed = pulseNoiseColor.x;

                float nv =
                    pNoise
                    * (hash(
                        texelCoord + fract(time * noiseSpeed)
                    ) - 0.5);

                pulseR = clamp(pulseR + nv, 0.0, 1.0);
                pulseG = clamp(pulseG + nv, 0.0, 1.0);
                pulseB = clamp(pulseB + nv, 0.0, 1.0);
            }

            // Apply the global pulse-group gate after all pulse modulation.
            pulseR *= groupGate;
            pulseG *= groupGate;
            pulseB *= groupGate;

            // Dark floor.
            float darkFloor = pulseNoiseColor.y;

            vec4 litColor =
                darkFloor > 0.0
                ? max(
                    color * vertexColor,
                    color * darkFloor
                )
                : color * vertexColor;

            // Pulse tint.
            vec3 tint = vec3(
                pulseNoiseColor.z,
                pulseNoiseColor.w,
                pulseColor.x
            );

            vec4 brightColor = vec4(
                color.rgb * tint * pulseColor.y,
                color.a
            );

            brightColor.rgb = applySaturation(
                brightColor.rgb,
                pulseColor.z
            );

            brightColor.rgb = applyHue(
                brightColor.rgb,
                pulseColor.w
            );

            color.r = mix(
                litColor.r,
                brightColor.r,
                pulseR
            );

            color.g = mix(
                litColor.g,
                brightColor.g,
                pulseG
            );

            color.b = mix(
                litColor.b,
                brightColor.b,
                pulseB
            );
        }

    } else {
        color *= vertexColor;
    }

    color *= ColorModulator;

    fragColor = linear_fog(
        color,
        vertexDistance,
        FogStart,
        FogEnd,
        FogColor
    );
}
