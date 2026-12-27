// Embedded Metal source lets the app and the standalone frame exporter
// use exactly the same fragment function without a separate metallib.
let inkSource = #"""
#include <metal_stdlib>
using namespace metal;

vertex float4 inkVertex(uint i [[vertex_id]]) {
    return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1);
}

float joinInk(float a, float b, float w) {
    float t = saturate(0.5f + (b-a) / (2*w));
    return mix(b,a,t) - w*t*(1-t);
}

// Closest generating disc on a line with linearly changing radius.
float stroke(float2 q, float2 a, float2 b, float ra, float rb) {
    float2 axis = b-a;
    float len = max(0.001f, length(axis));
    float x = dot(q-a,axis)/len;
    float h = length(q-a-axis*(x/len));
    float delta = rb-ra;
    float s = clamp(x+h*delta*rsqrt(max(0.0001f,len*len-delta*delta)),0.f,len);
    return length(float2(x-s,h))-mix(ra,rb,s/len);
}

float oval(float2 q, float2 r) {
    float2 u = q/r;
    float k = length(u);
    return (k-1)*k/max(0.0001f,length(u/r)) - (k < 0.0001f ? min(r.x,r.y) : 0);
}
float mask(float d, float aa) { return 1-smoothstep(-aa,aa,d); }
float shade(float2 p, float2 size) {
    float2 u = p/size;
    return exp(-dot(u,u));
}

static float2 taperInk(float2 p, float2 a, float2 b, float r0, float r1) {
    float2 v = p - a;
    float2 axis = b - a;
    float len = max(length(axis), 1e-3f);
    float s = (r0 - r1) / len;

    // 小圆已被大圆包住，退化为单个圆
    if (s >= 0.999f) {
        return float2(length(v) - r0, 0.0f);
    }

    float2 dir = axis / len;
    float along = dot(v, dir);
    float side = abs(v.x * dir.y - v.y * dir.x);
    float h = saturate((along - side * s / sqrt(1.0f - s * s)) / len);
    return float2(length(v - axis * h) - mix(r0, r1, h), h);
}

// 比椭圆略饱满的圆润轮廓，n 越大边越平；用梯度归一化近似距离。
static float softOval(float2 q, float2 r, float n) {
    float2 u = max(abs(q) / r, float2(1e-4f));
    float k = pow(pow(u.x, n) + pow(u.y, n), 1.0f / n);
    float2 g = pow(u / k, float2(n - 1.0f)) / r;
    return (k - 1.0f) / length(g);
}

// 侧脸的耳根向两边展开，耳尖略往后倾。
float profileHead(float2 p) {
    // 眼圈与前缘之间保留黑边，后脑向下接背。
    float2 skullR = float2(21.1f, p.y < 0.0f ? 20.4f : 18.8f);
    float skull = softOval(p, skullR, 2.02f);

    // 耳朵：左边斜、右边直，耳尖为半径 1.85f 的小圆弧
    const float2 root = float2(0.8f, -16.9f);
    const float2 tip = float2(3.4f, -41.7f);
    float2 ear = taperInk(p, root, tip, 10.1f, 1.85f);

    // 左缘微鼓、右缘基本保持直线；两端斜率归零，不产生折角
    float2 dir = normalize(tip - root);
    float side = dot(p - root, float2(-dir.y, dir.x));
    float w = 4.0f * ear.y * (1.0f - ear.y);
    ear.x -= mix(0.8f, 0.25f, smoothstep(-4.0f, 4.0f, side)) * w * w;

    // 窄圆角只作用于耳根，不改变脸宽和下颌
    return joinInk(skull, ear.x, 4.6f);
}

// Profile, facing left. The thigh narrows into the hock before the pad
// rolls off the floor. Bend one continuous contour around the leg axis.
float haunch(float2 p, float2 hip, float2 paw, float lift) {
    float k = smoothstep(0.f,1.f,lift);
    float push = smoothstep(1.f,16.f,paw.x-hip.x);
    // Flex above the pad. Its centre only rolls forward after toe-off.
    paw.x -= 0.9f*push*k;
    float2 axis = paw-hip;
    float u = saturate((p.y-hip.y)/max(6.f,axis.y));
    float knee = 4*u*(1-u);
    float2 v = p;
    v.x += knee*(0.3f+0.48f*push+0.45f*k);
    float2 ankle = mix(paw,hip,0.22f)+float2(-0.4f,0.3f);
    float leg = stroke(v,hip,ankle,16.6f,7.0f+push*0.48f);
    float angle = 0.48f*push*k;
    float2 q=p-paw;
    // Keep the heel rounded into the calf as the pad leaves the floor.
    q.x += 0.9f*push*smoothstep(0.f,7.f,q.x);
    float c=cos(angle), z=sin(angle);
    q=float2(c*q.x-z*q.y,z*q.x+c*q.y);
    float2 pad=float2(8.05f+1.0f*push-0.55f*k,7.1f-0.3f*k);
    return joinInk(leg,softOval(q,pad,2.20f),7.3f);
}

// 近腿压住远腿时的分隔弧线，返回覆盖强度 0..1。
float splitLine(float nearD, float farD, float t, float aa) {
    float edge = max(aa, 1e-3f);

    // 只保留腿中段，根部和脚端淡出
    float fade = smoothstep(0.16f, 0.43f, t)
               * (1.0f - smoothstep(0.87f, 1.12f, t));

    // 必须位于远腿内部，避免切到外轮廓
    float inside = smoothstep(0.2f, 1.9f, -farD);

    // 线贴着近腿外缘，两端同时变细；两次覆盖相减，小尺寸下不会偏粗
    float halfW = 0.43f * fade;
    float line = mask(nearD - (0.55f + halfW), edge)
               - mask(nearD - (0.55f - halfW), edge);

    return saturate(line * inside * fade);
}

// Project a local head feature using the same lateral pitch as the skeleton.
float3 rollPoint(float3 local, float2 yaw, float2 pitch) {
    float along=dot(local.yz,pitch);
    float up=dot(local.yz,float2(-pitch.y,pitch.x));
    float depth=yaw.y*along-yaw.x*local.x;
    return float3(local.x*yaw.y+along*yaw.x,0.54f*depth-up,depth+0.54f*up);
}

// Seated cross sections taper from the haunch to the neck. The rounded
// base lifts towards the folded hind paws, leaving room for the tail.
float seatedBody(float2 p, float side) {
    float a=abs(side), profile=a*a*a*a;
    float x=side>0 ? -p.x : p.x;
    float u=clamp((-p.y-15.f)/(32.f+10.f*a),0.f,1.14f);
    float front=27.5f+4.2f*a-5.8f*u*u-1.8f*u;
    float back=27.5f+1.5f*a+4.8f*profile-(7.f+14.f*profile+7.5f*a)*u*u;
    float center=(back-front)*0.5f;
    float width=(front+back)*0.5f;
    float lift=a*smoothstep(0.13f,0.76f,x/width)*(10.f-3.0f*profile);
    float base=softOval(float2(x-center,max(0.f,p.y+15.f)),float2(width,24.3f-lift),3.15f-0.90f*profile);
    return max(base,-p.y-57.f-10.f*a);
}

// Draw the callout at the same scale as the face, including offscreen previews.
float callout(float2 v) {
    // Separate slants and slightly uneven baselines keep the capitals
    // legible at cursor size. The O leans toward the exclamation mark.
    float2 o=v-float2(1.8f,0.3f);
    o.x+=0.11f*o.y;
    float d=abs(oval(o,float2(5.3f,5.95f)))-1.32f;
    const float2 letters[]={
        {-31,7},{-31.7f,-4.5f},{-26,1.6f},{-22.1f,-6.4f},{-20,6.3f},
        {-7.7f,-6.7f},{-14.7f,-7.4f},{-16.3f,4.5f},{-8.3f,5.8f},
        {10.4f,-7.1f},{12.7f,5.2f},{17.4f,-3.2f},{19.7f,5.4f},{26,-6.1f}
    };
    for(int i=1;i<14;++i) {
        if(i==5 || i==9) continue;
        d=min(d,stroke(v,letters[i-1],letters[i],1.46f,1.26f));
    }
    d=min(d,stroke(v,float2(-15.6f,-1.4f),float2(-9.2f,-1.2f),1.4f,1.32f));
    d=min(d,stroke(v,float2(31.1f,-8.1f),float2(29.4f,-0.3f),1.67f,1.31f));
    return min(d,length(v-float2(28.8f,4.4f))-1.7f);
}

float4 expressionMarks(float4 color,float2 p,float2 head,float side,float facing,float id,float frame,float aa) {
    const float4 gold=float4(1,0.73f,0.14f,1);
    if(id==-2.f && frame>1 && frame<25) {
        float alpha=smoothstep(1.f,3.f,frame)*(1-smoothstep(22.5f,25.f,frame));
        float scale=0.46f+0.54f*smoothstep(1.6f,4.2f,frame)*(1-smoothstep(19.4f,24.6f,frame));
        float2 center=float2(clamp(head.x+40*side,-49.5f,49.5f),max(-117.5f,head.y-63.f));
        center.y-=6.f*(1-scale);
        // In rear views the crown sits higher. Keep the bubble beside it.
        center.x=mix(center.x,side>0 ? -54.f : 54.f,smoothstep(0.12f,0.56f,-facing));
        float2 v=(p-center)/scale;
        if(abs(v.x)<50 && abs(v.y)<36) {
            float bubble=softOval(float2(v.x,v.y-0.03f*v.x),float2(44.6f,16.2f),2.32f);
            float2 link=clamp((head-center)/scale,float2(-44),float2(44));
            float dots=min(length(v-float2(0.55f*link.x,22.5f))-4.4f,length(v-float2(0.77f*link.x,30.8f))-2.7f);
            float border=min(abs(bubble)-1.3f,abs(dots)-0.8f);
            color=mix(color,float4(1),mask((min(bubble,dots)-2)*scale,aa)*alpha);
            color=mix(color,float4(0,0,0,1),mask(min(border,callout(v))*scale,aa)*alpha);
        }
    } else if(id==-3.f && frame>3 && frame<38) {
        float alpha=smoothstep(3.f,7.f,frame)*(1-smoothstep(34.f,38.f,frame));
        float2 w=float2(abs(p.x)-43-8*abs(side),p.y+34);
        if(abs(w.y)<16 && abs(w.x)<10) {
            w.x+=0.012f*w.y*w.y+1.1f*sin(frame*3);
            float waves=min(abs(w.x),abs(w.x-4))-0.65f;
            color=mix(color,float4(0.2f,0.2f,0.2f,1),mask(waves,aa)*alpha*0.6f*(1-smoothstep(8.f,16.f,abs(w.y))));
        }
        // A new heart leaves the cheek every 6.5 frames, two to the
        // right for each one to the left. Older hearts keep rising.
        alpha*=smoothstep(6.5f,9.f,frame);
        for(int i=0;i<3;++i) {
            float age=19.5f*fract((frame-6.9f-6.5f*i)/19.5f);
            float fade=alpha*smoothstep(0.f,1.4f,age)*(1-smoothstep(14.f,18.7f,age));
            float size=0.51f+0.55f*saturate(age/7.6f);
            float drift=3.f*sin(0.24f*frame-0.32f*age);
            float settle=smoothstep(30.f,36.f,frame);
            float2 origin=head+float2((i==1 ? -32 : 32)+2*side+drift,-19.f);
            origin.x+=mix(-5.f*facing,4.f,settle);
            origin.y+=5.f*cos(0.4f*(frame-21.f))+4.f*settle;
            // Ease into the ceiling only when the highest heart approaches
            // the top of the desktop surface (y = -140).
            origin.y = -joinInk(2.f*age-origin.y,128.f,6.f);
            float2 v=(p-origin)/size;
            v.x=abs(v.x-0.08f*v.y);
            float heart=stroke(v,float2(3.0f,-2.1f),float2(0,5.8f),3.22f,0.42f)*size;
            color=mix(color,float4(1),mask(heart-1.4f,aa)*fade);
            color=mix(color,gold,mask(heart,aa)*fade);
        }
    } else if(id==-4.f && frame>25 && frame<42) {
        float alpha=smoothstep(25.f,27.f,frame)*(1-smoothstep(40.f,42.f,frame));
        for(int i=0;i<5;++i) {
            float a=1.256637f*i+0.47f*frame;
            float2 v=p-head-float2(26*cos(a),-54+10*sin(a));
            if(dot(v,v)>49) continue;
            float star=length(v)-alpha*(3.45f+1.4f*cos(5*atan2(v.x,-v.y)));
            color=mix(color,float4(1),mask(star-1,aa)*alpha);
            color=mix(color,gold,mask(star,aa)*alpha);
        }
    }
    return color;
}

// Sample grain in local coordinates, fading it at cursor resolution.
float furGrain(float2 uv, float aa) {
    float2 cell=floor(float2(uv.x+0.34f*uv.y,uv.y)*float2(4.4f,2.6f));
    float3 h=fract(cell.xyx*float3(0.1031f,0.103f,0.0973f));
    h+=dot(h,h.yzx+33.33f);
    return (fract((h.x+h.y)*h.z)-0.5f)*(1-smoothstep(0.18f,0.65f,aa));
}

float3 cinnamon(float light, float2 uv, float aa) {
    float3 umber=float3(0.413f,0.189f,0.098f);
    float3 copper=float3(0.704f,0.352f,0.157f);
    float3 honey=float3(0.884f,0.562f,0.283f);
    float3 base=mix(umber,copper,smoothstep(0.f,0.71f,light));
    base=mix(base,honey,smoothstep(0.54f,1.14f,light));
    return base+0.037f*furGrain(uv,aa);
}

float3 silver(float light, float2 uv, float aa) {
    float3 base=mix(float3(0.395f,0.388f,0.407f),float3(0.992f,0.969f,0.947f),saturate(light));
    return base+(0.072f-0.05f*saturate(light))*furGrain(uv,aa);
}

// Keep the spine and contact points shared. Bend only the visible tail,
// curling its last few links over the near cheek when the cat settles.
float3 doubaoTail(float4 node, float u, float hook, float coil, float side) {
    float2 pos=node.xy;
    pos.x+=hook*(6*sin(u*6.283185f)-8*sin(u*3.141593f)*smoothstep(0.4f,0.9f,u)+2*u);
    pos.y+=hook*hook*(13*pow(u,9.f)-6*smoothstep(0.47f,0.82f,u));
    float bend=smoothstep(0.47f,1.f,u)*coil;
    pos.x-=side*11.f*bend;
    pos.y+=12.5f*bend-2.6f*sin(3.141593f*bend);
    float radius=mix(node.w,3.55f-0.72f*u,0.91f);
    return float3(pos,radius+coil*1.92f);
}

fragment float4 inkFragment(float4 pixel [[position]], constant float4* f [[buffer(0)]],
                            constant float4& view [[buffer(1)]]) {
    float2 p = pixel.xy * view.xy - view.zw;
    float aa = max(0.18f, view.x * 0.68f);
    float4 hip=f[0], chest=f[1], head=f[2], face=f[3], act=f[4], gait=f[5];
    bool doubao=f[44].x==1;
    bool tiaotiao=f[44].x==2;
    bool xiongxiong=f[44].x==3;
    bool coat=doubao || tiaotiao;
    float curl=saturate(-gait.w);
    float tucked=saturate(-act.z);
    act.z=max(0.f,act.z);
    float nearTail=1-smoothstep(-0.66f,0.66f,gait.x);
    float2 pitch=f[43].zw;
    float front = smoothstep(-0.32f,0.32f,gait.y);
    float swat=act.w < -1 ? 0 : (f[16].w-f[10].w)*act.z;
    // Keep the same joints for all coats. Doubao's slimmer silhouette
    // comes from the stroke radii, never a second shift during a tap.
    float leanCoat=(1-curl)*(1-tucked);
    // The shoulders and neck carry the cheek into the chest in a frontal view.
    float breadth=gait.y*gait.y;
    chest.w+=1.2f*breadth;
    float shadow = 0.15f*shade(p,float2(24+16*abs(gait.x),10+7*abs(gait.y)));
    shadow=mix(shadow,0.27f*shade(p,float2(23,8)),curl);
    float supine=act.w==-4.f ? smoothstep(26.f,28.8f,act.z)*(1-smoothstep(38.7f,41.6f,act.z)) : 0;
    if(supine>0) {
        // The back and head now carry the weight. The projected tail
        // shadow follows the tip, with two softer lobes below the legs.
        float sign=hip.x>chest.x ? 1.f : -1.f;
        float2 ground=float2(sign*p.x,p.y);
        float contact=0.26f*shade(ground+float2(9,0),float2(42,11));
        contact+=0.15f*shade(ground+float2(36,0),float2(18,6));
        contact+=0.17f*shade(ground-float2(-11,15),float2(9,5));
        contact+=0.16f*shade(ground-float2(21,13),float2(10,5));
        float line=stroke(p,float2(22*sign,-1),f[41].xy+float2(0,16),3.2f,1.8f);
        contact+=0.13f*exp(-0.052f*pow(max(0.f,line+2.f),2.f));
        shadow=mix(shadow,min(0.22f,contact),supine);
    }
    float body = stroke(p,hip.xy,chest.xy,hip.w,chest.w);
    float spine=body;
    float2 belly=mix(hip.xy,chest.xy,0.56f)+float2(0,7.6f*act.y);
    body=joinInk(body,oval(p-belly,float2(15+6*act.y,15+3.f*act.y)),7);
    body=joinInk(body,stroke(p,hip.xy,belly,hip.w-1,14+2*act.y),6);
    // Keep the belly on the underside. Repeated smooth unions otherwise
    // add their radii to the back and leave a bump at the hip.
    float back = 1-smoothstep(-8.f,1.f,p.y-belly.y);
    float lateral = smoothstep(0.30f,1.f,abs(gait.x));
    body=mix(body,spine-1.85f,back*(0.4f+0.6f*lateral));
    body+=gait.z*(1-back)*1.4f;
    // A diagonal stance exposes the round flank above the planted heel.
    float flank=smoothstep(0.24f,0.75f,abs(gait.x))*(1-gait.z)*(1-act.y);
    float rise=smoothstep(0.f,16.f,hip.y-p.y);
    body+=flank*rise*1.10f;
    float neck=stroke(p,chest.xy,head.xy,14.6f+4.3f*breadth,14.1f+4.1f*breadth);
    body=joinInk(body,neck,6.5f);
    if(doubao) body+=leanCoat*(3.1f+1.15f*(1-back));
    float tail = 200, wrap = 0, tailU=0;
    float trunk=body;
    // Keep the upright tail below the crown in both end-on views.
    float foreshorten=coat ? 0.92f*smoothstep(0.80f,0.98f,abs(gait.y))*(1-curl)*(1-tucked) : 0;
    float raisedTail=saturate(f[44].y);
    foreshorten*=1-raisedTail;
    float backView=smoothstep(0.f,0.65f,-gait.y)*(1-tucked)*(1-curl);
    if (doubao) {
        float upright=smoothstep(27.f,53.f,hip.y-f[41].y)*(1-curl);
        float hook=gait.y*gait.y*upright;
        // Seen from behind, the upright hook projects onto the back.
        hook*=(1-backView)*(1-2*smoothstep(-0.18f,0.18f,gait.x));
        float tuckTail=0.85f*upright*smoothstep(0.33f,0.92f,-gait.y)*(1-tucked);
        // Only tuck an upright hook that still projects onto the back.
        // An outward curl must remain outside the flank.
        tuckTail*=(1-raisedTail)*(1-smoothstep(15.f,34.f,abs(f[41].x-hip.x)));
        foreshorten=max(foreshorten,tuckTail);
        float coil=tucked*f[41].z*nearTail;
        float sign=f[18].x>hip.x ? 1.f : -1.f;
        float3 a=doubaoTail(f[18],0,hook,coil,sign);
        a.y+=foreshorten*max(0.f,head.y-a.y);
        for(int i=18; i<41; ++i) {
            float3 b=doubaoTail(f[i+1],float(i-17)/23.f,hook,coil,sign);
            b.y+=foreshorten*max(0.f,head.y-b.y);
            float height=saturate((hip.y-b.y)/max(1.f,hip.y-head.y));
            b.x=mix(b.x,mix(hip.x,head.x,height),tuckTail*smoothstep(0.f,0.46f,height));
            float link=stroke(p,a.xy,b.xy,a.z,b.z);
            if(raisedTail>0 && link<tail) {
                float2 axis=b.xy-a.xy;
                float u=saturate(dot(p-a.xy,axis)/max(dot(axis,axis),0.0001f));
                tailU=(float(i-18)+u)/23.f;
            }
            tail=min(tail,link);
            a=b;
        }
    } else {
        float radius=tiaotiao ? 7.5f : f[18].w;
        float2 a=f[18].xy;
        a.y+=foreshorten*max(0.f,head.y-a.y);
        for(int i=18; i<41; ++i) {
            // The ringed coat is fullest at mid-tail.
            float t=float(i-17)/23.f;
            float next=tiaotiao ? 7.5f+t*(3.0f-3.6f*t) : f[i+1].w;
            float2 b=f[i+1].xy;
            b.y+=foreshorten*max(0.f,head.y-b.y);
            float link=stroke(p,a,b,radius,next);
            if(link<tail) {
                wrap=f[i].z;
                if(tiaotiao || raisedTail>0) {
                    float2 axis=b-a;
                    float u=saturate(dot(p-a,axis)/max(dot(axis,axis),0.0001f));
                    tailU=(float(i-18)+u)/23.f;
                    if(tiaotiao) wrap=mix(wrap,f[i+1].z,u);
                }
            }
            a=b;
            radius=next;
            tail=min(tail,link);
        }
    }
    body = joinInk(body,tail,5+7*gait.z+(doubao ? 6.f*backView : 0.f));
    // Evaluate legs on distinct layers. Only blend a root with the torso,
    // never let a previously drawn leg become part of the next joint.
    float torso = body;
    // The abdominal arc drops in a little between the distant legs.
    float midline=oval(p-float2(belly.x,-21.8f),float2(17.6f,7.5f));
    if(doubao) midline+=5.1f*leanCoat;
    // The underside relaxes as the legs pass, lifts again on extension.
    float passage=min(abs(f[8].x-f[11].x),abs(f[14].x-f[17].x));
    float tuck=1-smoothstep(15.f,27.f,passage);
    torso=mix(torso,joinInk(torso,midline-4.7f*tuck,5),gait.z);
    // A folded hind leg carries the belly into the inside of the thigh.
    // Follow the nearer hock and fade the bridge before the pad lands.
    float4 rear = gait.x < 0 ? f[14] : f[8];
    float high = (rear.z*0.54f-rear.y)/(1+0.54f*0.54f);
    float hindFold = smoothstep(6.5f,14.f,high)*gait.z;
    float foldIn = smoothstep(-16.f,1.f,(rear.x-hip.x)*gait.x);
    float2 flankStart = float2(belly.x,-25.6f+3.f*foldIn);
    float2 hock = float2(rear.x+gait.x*1.2f,rear.y-1.2f);
    float curve = stroke(p,flankStart,hock,8.3f,8.1f);
    if(doubao) curve+=2.1f*leanCoat;
    torso=mix(torso,joinInk(torso,curve,4.f),hindFold);
    body=torso;
    float4 legD, legT, depth;
    float seam=0, strike=0, pawMask=0, pawLine=0;
    for(int i=6; i<18; i+=3) {
        float4 a=f[i], c=f[i+1], b=f[i+2];
        bool fore = i==9 || i==15;
        // Invert the floor projection for contact shadow falloff.
        float height=(b.z*0.54f-b.y)/(1+0.54f*0.54f);
        float planted = saturate(1-(height-5.8f)/9.f);
        shadow += (1-supine)*(1-curl)*planted*0.17f*shade(p-b.xy-float2(0,6),float2(10,3.9f));
        float d = 200;
        float2 start=a.xy;
        float r=a.w;
        for (int j=1;j<=6;++j) {
            float t = j/6.f;
            float2 end = mix(mix(a.xy,c.xy,t),mix(c.xy,b.xy,t),t);
            float radius = mix(a.w,b.w,t*(1.55f-0.55f*t));
            d = min(d, stroke(p,start,end,r,radius));
            start=end; r=radius;
        }
        if (gait.z > 0) {
            float2 mirror = float2(gait.x > 0 ? -1 : 1,1);
            float lift = saturate((height-5.8f)/8);
            if (fore) {
                float2 toe=p-b.xy;
                float sole=oval(toe+float2(-0.65f*gait.x,0),float2(7.25f-0.65f*lift,6.15f));
                d=mix(d,joinInk(d,sole,1.8f),gait.z);
            } else {
                float2 socket = mix(hip.xy, a.xy, 0.12f)-float2(2.8f*gait.x,-0.6f);
                float hind=haunch(p*mirror,socket*mirror,b.xy*mirror,lift);
                d=mix(d,hind,gait.z);
            }
        }
        float t = saturate(dot(p-a.xy,b.xy-a.xy)/max(1.f,dot(b.xy-a.xy,b.xy-a.xy)));
        if(doubao) {
            // Taper thigh and upper arm more than the rounded pads.
            d+=mix(1.25f,0.65f,gait.z)*(1-curl);
            d+=leanCoat*mix(fore ? 1.7f : 2.8f,0.86f,smoothstep(0.1f,0.98f,t));
            // In a frontal view a distant heel can peek out at the centre
            // of the chest. Occlude only that overlap, never a passing foot.
            if(!fore) {
                float between=1-smoothstep(6.f,12.f,abs(b.x-0.5f*(f[11].x+f[17].x)));
                float behind=smoothstep(0.78f,0.94f,gait.y)*smoothstep(10.f,25.f,chest.z-b.z);
                float planted=1-abs(f[16].w-f[10].w);
                d+=8.f*between*behind*leanCoat*planted;
            }
        }
        float z = mix(a.z,b.z,t);
        int k=(i-6)/3;
        legD[k]=d;
        legT[k]=t;
        depth[k]=z+24*c.w*front;
        float nearSide = smoothstep(-3.f,7.f,z-(fore ? chest.z : hip.z)+4.f);
        float weight = max(nearSide*0.085f,c.w*front*0.26f);

        float line = mask(abs(d-0.32f)-0.34f,aa)*smoothstep(0.02f,mix(0.64f,0.25f,c.w),t);
        seam = max(seam,line*weight*(1-c.w)*(1-gait.z));
        if(c.w>0) {
            strike=c.w;
            pawLine=line*weight*c.w;
            pawMask=c.w*mask(d+1,aa);
        }
        // Never bridge a gap between the paw and chest at the apex.
        float blend = mix(fore ? 5.f : 7.f+3*gait.z,0.25f,smoothstep(0.12f,0.84f,t));
        // Round only the inside of the leg-to-belly junction. The outside
        // edge and the gap between grounded paws remain separate.
        float inner=smoothstep(1.f,7.f,(p.x-b.x)*(fore ? -gait.x : gait.x));
        blend+=gait.z*inner*(8.2f+4.f*hindFold)*(1-smoothstep(0.61f,0.97f,t));
        if (!fore) blend*=1-0.94f*back*lateral;
        float merged=joinInk(torso,d,mix(blend,0.12f,c.w));
        // Round the tiny notch where front and rear contours meet under the belly.
        float overlap=gait.z*smoothstep(2.f,9.f,torso)*(1-smoothstep(0.55f,0.9f,t));
        body=joinInk(body,merged,max(0.001f,(4.3f+4.f*hindFold)*overlap));
    }
    float2 seatPoint=p;
    if(doubao) seatPoint.x*=1.19f;
    float seatTorso=trunk;
    if (head.w>0.f) {
        seatTorso=seatedBody(seatPoint,gait.x);
        float bridge=coat ? 1.f : smoothstep(0.32f,0.83f,-gait.y);
        if(bridge>0.f) {
            // The seated profile ends at a fixed height. Bridge it to the
            // moving head, even when the rear view projects the head higher.
            float top=51.f+10.f*abs(gait.x);
            float shoulders=-joinInk(-seatTorso,p.y+top,9.f);
            float nape=stroke(p,chest.xy,head.xy+float2(0,6),15.f,12.6f);
            seatTorso=mix(seatTorso,joinInk(shoulders,nape,8.f),bridge);
        }
        float seat=joinInk(seatTorso,tail,8.f);
        body=mix(body,seat,head.w);
    }
    if (tucked>0.f) {
        float2 flankPos=p-hip.xy;
        flankPos.x-=0.22f*nearTail*flankPos.y;
        float rump=softOval(flankPos,float2(18.7f+9.3f*nearTail,20.6f-nearTail),2.32f);
        float ribs=oval(p-float2(3,-9),float2(17.5f,19.6f));
        if(doubao) { rump+=1.65f; ribs+=1.25f; }
        body=mix(body,joinInk(joinInk(rump,ribs,8.f),tail,5.f),tucked);
    }
    // Preserve the two forelegs' depth visibility for the white tips.
    float2 foreVisible=0;
    for(int k=0;k<4;++k) {
        float behind=200, visible=1;
        for(int j=0;j<4;++j) {
            if(j==k) continue;
            float nearer=smoothstep(-1.4f,1.4f,depth[k]-depth[j]);
            behind=min(behind,legD[j]+(1-nearer)*60);
            visible*=1-(1-nearer)*mask(legD[j],aa);
        }
        if(k%2==1) foreVisible[(k-1)/2]=visible;
        float boundary=behind;
        float edge=splitLine(legD[k],boundary,legT[k],aa);
        // Far-side legs should disappear behind the belly, with no
        // floating seams or crossing lines through the torso.
        edge*=mix(1.f,smoothstep(-0.5f,3.5f,depth[k]-3.f),gait.z);
        seam=max(seam,edge*visible*mix(0.11f,0.23f,gait.z));
    }

    // All facial features live in the same rolled, projected head frame.
    // Scale the entire face about its projected anchor, including ears,
    // eyelids and mouth. Convert distances back before joining the neck.
    float headScale=doubao ? 0.93f : 1.f;
    float faceAA=aa/headScale;
    float2 v=p-head.xy;
    float2 q=float2(dot(v,face.wz),dot(v,float2(-face.z,face.w)))/headScale;
    float side=face.x, facing=face.y, profile=pow(abs(side),4.f);
    // Let the forehead taper into the ears. Keep the lower cheek full around the eye line.
    float oblique=side*side;
    float w=25.4f-4.2f*oblique;
    float2 cheekPos=q-float2(0,1.7f);
    float skull=softOval(cheekPos,float2(w,cheekPos.y<0 ? 18.9f-4.5f*oblique : 19.0f+1.3f*oblique),2.17f-0.13f*oblique);
    if(tiaotiao) {
        // A round, high crown and full cheeks around the shared eye line.
        skull=softOval(cheekPos,float2(26.1f-2.45f*oblique,22.1f-0.9f*oblique),2.04f);
    }
    skull=mix(skull,oval(q,float2(23.0f,19.6f)),curl);
    float profileMix=smoothstep(0.84f,1.f,abs(side))*(1-curl);
    float overlap=smoothstep(0.755f,0.965f,abs(side));
    float2 local=float2(side>0 ? -q.x : q.x,q.y);
    float sleepLid=smoothstep(0.58f,0.94f,gait.w);
    float eye=0, fold=0, pupil=0, apricot=0, faceSight=0;
    float call=act.w==-2.f ? smoothstep(0.6f,4.8f,act.z)*(1-smoothstep(19.2f,25.7f,act.z)) : 0;
    float dome=skull;
    float earSurface=0;
    // The raised wrist identifies the near ear even when the face turns front-on.
    float liftEar=abs(swat);
    for (int i=-1; i<=1; i+=2) {
        float s=float(i);
        float2 base=float2(s*12.3f*facing-2.6f*side,-9.6f+6.4f*oblique-3.2f*s*side);
        float2 tip=float2(s*(15.1f+1.5f*act.y)*facing-side,-34.65f+2.6f*oblique-5.4f*s*side);
        tip.x+=s*1.75f*facing*tucked;
        float nearLift=max(0.f,s*swat), farLift=max(0.f,-s*swat);
        tip+=float2(-s*(3.35f*farLift+4.2f*nearLift),-4.4f*nearLift-0.85f*farLift);
        base.x+=s*(9.5f*nearLift+0.65f*farLift);
        base.y+=4.3f*liftEar;
        // In a turn, let the far ear slip behind the near one before the profile takes over.
        float2 nearTip=float2(-3.4f*side,-41.7f);
        tip=mix(tip,nearTip+float2(0,s*side>0 ? 6.0f : 0.0f),overlap);
        if(call>0) {
            // The near ear fans outward, while the far one remains upright.
            float fan=call*smoothstep(0.f,0.6f,facing)*(1-profileMix);
            float nearEar=max(0.f,-side*s);
            tip.x+=s*fan*(0.45f+16.1f*nearEar);
            tip.y+=fan*(3.1f-6.25f*nearEar);
            base.x+=s*fan*4.2f*nearEar;
        }
        if (s*facing<0) tip+=float2(-6.3f,3.0f)*f[42].y;
        if(coat) {
            // Spread the ear roots along the crown. Keep the forehead visible
            // between them as the far ear recedes into the profile.
            float spread=s*facing*(1-overlap)*(1+1.25f*oblique);
            base.x+=2.9f*spread;
            tip.x+=2.5f*spread;
            if(tiaotiao) {
                base+=float2(3.6f*s*overlap,-1.8f);
                tip.x+=4.1f*s*overlap;
                tip.y=0.51f*tip.y-7.25f+1.65f*s*side-2.f*call*max(0.f,s*side);
            }
        }
        if (curl>0) {
            // Flatten the ears against the head as it passes under the body.
            float press=smoothstep(-0.20f,1.0f,pitch.y-0.35f*pitch.x);
            float foldAngle=0.12f+0.88f*press;
            float3 root=float3(10.8f*s,-2,10);
            float3 apex=root+float3(s*3.4f,-17*sin(foldAngle),23*cos(foldAngle));
            if(tiaotiao) apex=mix(root,apex,0.55f);
            base=mix(base,rollPoint(root,gait.xy,pitch).xy,curl);
            tip=mix(tip,rollPoint(apex,gait.xy,pitch).xy,curl);
        }
        float2 mid=mix(base,tip,0.5f)+float2((1.3f+1.9f*oblique)*s*facing,0);
        mid.x += s*(1.75f*farLift+0.65f*nearLift);
        float ear=200;
        float2 a=base;
        float earRoot=tiaotiao ? 8.7f : (doubao ? 10.2f : 12.f);
        float r=earRoot;
        for(int j=1; j<=9; ++j) {
            float u=j/9.f;
            float2 b=mix(mix(base,mid,u),mix(mid,tip,u),u);
            // A fuller root and a slight bend towards the tip as the ear folds.
            b.x-=s*nearLift*0.68f*smoothstep(0.25f,0.62f,u)*(1-smoothstep(0.6f,0.94f,u));
            float next=earRoot-u*(5.95f+4.3f*u)-liftEar*(1.1f*u*(1-u)+0.1f*u);
            next+=nearLift*(4.7f*u*(1-u)+0.45f*u);
            if(coat) next=earRoot-u*(1.35f+(earRoot-4.8f)*u);
            ear=min(ear,stroke(q,a,b,r,next));
            a=b; r=next;
        }
        skull=joinInk(skull,ear,coat ? 2.5f : 6.9f-1.4f*profile);
        if(coat) {
            earSurface=max(earSurface,mask(ear,max(faceAA,1.1f)));
            float inside=smoothstep(-0.35f,0.48f,facing-0.42f*s*side);
            apricot=max(apricot,inside*smoothstep(0.6f,5.4f,-ear));
        }
        // Show the inside of the near ear when the two tips overlap.
        float height = smoothstep(15.f,30.f,-q.y);
        float visible = smoothstep(0.87f,0.995f,-s*side);
        fold=max(fold,visible*height*mask(abs(ear+3.2f)-0.34f,aa)*0.16f);
        if (nearLift>0.f) {
            float2 innerTip=tip+float2(s*1.35f,6.8f);
            float inner=taperInk(q,base-float2(s*0.8f,0),innerTip,8.25f,3.55f).x;
            fold=max(fold,mask(abs(inner)-0.36f,aa)*smoothstep(14.f,25.f,-q.y)*smoothstep(11.f,17.f,s*q.x)*nearLift*0.24f);
        }
        float z=(18*facing-s*9.7f*side)/20.45f;
        float rx=6.32f*pow(max(0.11f,z),0.83f);
        float ry=0.95f+4.98f*act.x;
        float x=clamp(s*9.7f*facing+side*19.6f,-w+rx+0.9f,w-rx-0.9f);
        float y=6.4f+act.y*1.2f-3.7f*s*side-2.5f*profile;
        x=mix(x,18.1f*side,profileMix);
        y=mix(y,1.7f,profileMix);
        rx=mix(rx,2.18f,profileMix);
        if(act.w==-2.f) {
            float lift=call*(1-profileMix);
            x+=lift*(0.75f*s-2.1f*side);
            y-=0.6f+lift*(2.12f-1.32f*s*side);
            rx+=0.95f*max(0.f,side*s);
        }
        float sight=smoothstep(0.10f,0.28f,z);
        if (curl>0) {
            float3 globe=rollPoint(float3(9.1f*s,16.1f,-3.2f),gait.xy,pitch);
            float facingEye=globe.z/21.1f;
            // Keep the gold rim inside the cheek as the face turns away.
            float2 center=globe.xy/max(1.f,length(globe.xy/float2(16.4f,13.9f)));
            x=mix(x,center.x,curl);
            y=mix(y,center.y,curl);
            rx=mix(rx,5.5f*max(0.3f,sqrt(max(0.f,facingEye))),curl);
            ry=mix(ry,5.35f-2.1f*abs(pitch.y),curl);
            sight=mix(sight,smoothstep(0.15f,0.40f,facingEye),curl);
        }
        x+=1.45f*tucked*side*profileMix;
        float2 e=q-float2(x,y+(3.f-1.4f*tucked+0.65f*profileMix*tucked)*sleepLid);
        float ring=oval(e,float2(rx,ry));
        float hole=oval(e,max(float2(0.1f),float2(rx*0.7f,ry-1.55f)));
        float lid=ring;
        if (sleepLid>0) {
            // Lower circular arc with round ends, in the tilted face frame.
            float2 v=float2(abs(e.x)*mix(1.f,2.65f,profileMix*tucked),e.y+5.f);
            float2 end=float2(5.f,4.f);
            float arc=v.x*end.y>v.y*end.x ? length(v-end) : abs(length(v)-length(end));
            lid=mix(lid,arc-0.91f,sleepLid);
        }
        // Close the pupil before the upper edge reaches the curved lid.
        lid=max(lid,-hole-2.5f*sleepLid);
        if (act.w==-2.f || act.w==-3.f) {
            float2 v=float2(abs(e.x),e.y-4);
            if(act.w==-2.f) v.y-=0.32f;
            float2 tip=float2(rx*0.94f,-3.f);
            float arc=v.x*tip.y<v.y*tip.x ? length(v-tip) : abs(length(v)-length(tip));
            lid=mix(lid,arc-(act.w==-2.f ? 1.04f : 0.94f),1-act.x);
        } else if(act.w==-4.f && act.z>10 && act.z<42) {
            float2 v=e*float2(5.8f/rx,1);
            float radius=length(v);
            float phase=fract((atan2(v.y,v.x)+0.5f*act.z)/6.283185f-radius/3.2f);
            lid=max(radius-5.7f,abs(phase-0.5f)*3.2f-0.75f);
        }
        faceSight=max(faceSight,sight);
        eye=max(eye,mask(lid,faceAA)*sight);
        if(coat) pupil=max(pupil,mask(ring,faceAA)*sight*(1-sleepLid)*act.x);
    }
    if (profileMix > 0 && !tiaotiao) {
        skull=mix(skull,profileHead(local),profileMix);
        earSurface=mix(earSurface,1.f,profileMix);
        float innerEar=taperInk(local,float2(0,-17),float2(3.1f,-31.3f),7.7f,2.0f).x;
        float earArc=mask(abs(innerEar)-0.38f,aa)*smoothstep(18.f,28.f,-q.y);
        fold=mix(fold,0.19f*earArc,profileMix);
    }
    skull*=headScale;
    dome*=headScale;
    // Hide the face on the far side of a somersault.
    float occluded=curl*smoothstep(0.f,14.f,hip.z-head.z)*mask(body,aa);
    eye*=1-occluded;
    fold*=1-occluded;
    float d=joinInk(body,skull,5.5f);
    float cheek = (1-0.85f*profileMix)*(smoothstep(0.33f,0.94f,abs(q.x)/w))* mask(abs(skull-0.2f)-0.36f,aa)*smoothstep(0.f,13.f,q.y)*0.14f;
    float detail = max(pawLine,seam*(1-pawMask))*(1-mask(skull,aa)*front);
    detail=max(detail,max(fold,cheek*front*(1-occluded)));
    // Keep the curled tail legible where it overlaps the black belly.
    detail*=1-tucked;
    float exposed=nearTail*(1-mask(skull,aa))*smoothstep(0.f,0.5f,-dfdy(tail)/view.y);
    detail=max(detail,wrap*0.26f*mask(abs(tail)-0.46f,aa)*mix(1.f,exposed,tucked));
    float cap=oval(q-float2(4,0),float2(22,20.f-1.5f*nearTail));
    float rim=mix(1-smoothstep(-18.f,-12.f,q.y),smoothstep(6.f,16.f,q.x),nearTail);
    detail=max(detail,tucked*0.22f*rim*mask(abs(cap)-0.40f,aa));
    float foldedEdge=0, foldedPad=0;
    if(supine>0) {
        // Trace the folded near paws where they overlap the belly,
        // even if the head projects in front of the shoulder.
        for(int k=0;k<4;++k) {
            float visible=supine*smoothstep(12.f,40.f,depth[k])*smoothstep(-0.1f,0.37f,legT[k]);
            float line=mask(abs(legD[k]-0.2f)-0.46f,aa);
            foldedEdge=max(foldedEdge,line*visible);
            foldedPad=max(foldedPad,mask(legD[k],aa)*visible);
        }
        detail=max(detail,0.23f*foldedEdge);
    }
    // Fade the two edges into the rump instead of outlining the joint.
    float tailTop=raisedTail*smoothstep(0.f,0.22f,tailU);
    // The coloured coats grow out of the flank. Blend along the strand
    // and soften the sides at its base, leaving the free tip crisp.
    float rootDistance=length(p-f[18].xy);
    float rootFade=smoothstep(0.f,0.47f,tailU)*smoothstep(2.f,18.f,rootDistance);
    float coatEdge=mask(tail,aa+raisedTail*(0.45f+3.8f*(1-rootFade)));
    float coatTop=raisedTail*rootFade;
    detail*=1-tailTop*mask(tail,aa);
    detail=max(detail,0.26f*tailTop*mask(abs(tail)-0.40f,aa));
    detail*=mask(d+1.15f,aa);
    float3 ink=mix(float3(0.026f,0.026f,0.029f),float3(1),detail);
    ink=mix(ink,float3(1,0.765f,0.145f),eye*mask(skull,aa));
    if (xiongxiong && d<aa) {
        // Keep the bib on the breastbone as the head turns and the chest lowers.
        float seat=head.w;
        float2 bib=p-chest.xy-float2((13+5*seat)*gait.x,2-8*seat);
        bib.x+=0.22f*gait.x*bib.y;
        float width=(6.5f-3.6f*pow(abs(gait.x),4.f))*(1-0.027f*clamp(bib.y,-7.f,11.f));
        float white=mask(oval(bib,float2(width,8.2f)),max(aa,1.15f));
        white*=smoothstep(-0.24f,0.04f,gait.y)*mask(mix(trunk,seatTorso,seat)+1.f,aa);
        // Clip each cap to the last pad and turn it with the wrist.
        // At the silhouette the final ink mask already antialiases the edge.
        // Inside the body clip strictly to the foreleg, even at a crossing.
        float edge=aa*smoothstep(-aa,0.f,d);
        float clear=smoothstep(-1.f,1.f,torso);
        float toes=0;
        for(int k=1;k<4;k+=2) {
            float4 paw=f[8+3*k];
            float2 axis=paw.xy-mix(f[7+3*k].xy,f[6+3*k].xy,0.35f);
            float span=length(axis);
            axis/=max(0.001f,span);
            float2 tip=p-paw.xy-axis*(1.7f*paw.w);
            float cap=mask(length(tip)-1.66f*paw.w,max(aa,0.95f))*smoothstep(0.f,3.f,span);
            float ahead=smoothstep(0.f,8.f,depth[k]-max(hip.z,chest.z))*front;
            float visible=foreVisible[(k-1)/2]*max(clear,ahead);
            toes=max(toes,cap*mask(legD[k]-edge,aa)*visible);
        }
        white=max(white*(1-supine),toes*(1-seat));
        // Only the curled or foreground tail lies over the chest.
        white*=1-mask(tail,aa)*max(wrap,1-front);
        white*=smoothstep(0.f,aa,skull)*(1-tucked)*(1-curl);
        ink=mix(ink,float3(0.96f,0.94f,0.91f)-0.065f*toes,white);
    }
    if (coat && d<aa) {
        // Torso light sweeps down the flank, with the chin casting a soft
        // shadow. Shade each leg by its depth relative to its own shoulder.
        float2 flank=p-hip.xy;
        float rearLeg=0, foreLeg=0;
        float whitePaw=0;
        for(int k=0;k<4;k++) {
            bool fore=(k%2)==1;
            float plane=(k<2 ? gait.x : -gait.x)+(fore ? gait.y : -gait.y)*0.75f;
            float closeness=smoothstep(-0.38f,0.38f,plane+f[7+3*k].w);
            float coverage=mask(legD[k],max(aa,2.f*(1-legT[k])));
            float exposed=coverage*smoothstep(0.18f,0.85f,legT[k]);
            float wrist=0;
            if(tiaotiao && fore) {
                // Both forepaws have white fur. A raised wrist catches
                // light farther up the arm, still behind nearer limbs.
                float reach=f[7+3*k].w;
                wrist=coverage*smoothstep(mix(0.22f,0.02f,reach),mix(0.88f,0.62f,reach),legT[k]);
            }
            // Shade only the visible leg, even where the nearer pad's
            // light fades into the shoulder or it tucks under the belly.
            for(int j=0;j<4;j++) {
                if(j==k) continue;
                float nearer=smoothstep(-1.4f,1.4f,depth[j]-depth[k]);
                float visible=1-nearer*mask(legD[j]-0.4f,aa);
                exposed*=visible;
                wrist*=visible;
            }
            float ahead=smoothstep(1.f,12.f,depth[k]-max(hip.z,chest.z));
            float visible=mix(smoothstep(0.f,4.5f,torso),1.f,ahead*closeness);
            whitePaw=max(whitePaw,wrist*visible);
            exposed*=visible;
            rearLeg=max(rearLeg,exposed*(1-closeness));
            foreLeg=max(foreLeg,exposed*closeness);
        }
        float limbs=(1-tucked)*(1-head.w);
        float seat=head.w;
        float onFloor=max(tucked,head.w);
        float tailBase=mix(trunk,seatTorso,head.w);
        tailBase=mix(tailBase,oval(flank,float2(26,20)),tucked);
        // The neck is part of the silhouette, never an occluder over the
        // crown. Blend the lower nape into the back in head-local space.
        // Sitting cats turn their heads independently of the tail and hips.
        float rearView=smoothstep(0.25f,0.70f,-facing)*(1-tucked)*(1-curl);
        float inFront=1-rearView*smoothstep(1.f,18.f,v.y);
        float visible=(1-occluded)*inFront;
        if(tiaotiao) {
            float fur=0.06f+0.89f*smoothstep(-20.f,15.f,p.y-belly.y);
            fur+=0.22f*shade(p-chest.xy-float2(0,8),float2(19,20));
            fur=mix(fur,0.68f,rearLeg*limbs*smoothstep(-2.f,4.f,torso));
            fur=mix(fur,0.98f,foreLeg*limbs);
            fur=mix(fur,max(fur,0.92f),whitePaw*limbs*(1-curl)*(1-supine));
            if(seat>0) {
                float along=14*gait.x;
                float chestLight=shade(p-float2(along,-25),float2(20,31));
                float haunchLight=shade(p+float2(along,6),float2(17,16));
                float coatLight=0.13f+0.44f*smoothstep(-45.f,3.f,p.y)+0.38f*haunchLight;
                coatLight+=0.64f*chestLight*front;
                float2 armPoint=p-float2(along,0);
                armPoint.x=abs(armPoint.x)-6.8f*abs(gait.y);
                float arm=stroke(armPoint,float2(0,-32),float2(0,1),8.3f,5.6f);
                float light=front*smoothstep(-35.f,-13.f,p.y);
                coatLight=min(coatLight,0.88f)-0.23f*mask(arm-1.8f,4.3f)*light;
                coatLight=mix(coatLight,0.98f,mask(arm,2.6f)*light);
                fur=mix(fur,coatLight,seat);
            }
            fur-=0.12f*front*shade(q-float2(0,15),float2(20,11));
            fur-=0.12f*(1-smoothstep(0.f,6.f,-d));
            ink=silver(fur,flank,aa);

            float band=0.5f-0.5f*cos(26.6f*min(0.945f,tailU));
            float light=0.09f+0.49f*smoothstep(0.02f,0.98f,band)-0.13f*tailU;
            light+=0.095f*smoothstep(0.f,7.f,-tail);
            // Keep the first ring close to the colour of the adjoining fur.
            float bandStrength=smoothstep(0.09f,0.53f,tailU);
            light=mix(light,mix(fur,light,0.48f+0.52f*bandStrength),raisedTail);
            float3 plume=silver(light,flank,aa);
            float fade=smoothstep(0.04f,0.28f,tailU)*smoothstep(-1.f,7.f,tailBase)*(1-foreLeg*limbs);
            ink=mix(ink,plume,mask(tail,2.2f)*fade);

            // Carry the three tapered bars around the crown with the eyes.
            float2 brow=q-float2(14.f*side,0);
            float lengthwise=saturate((brow.y+18.f)/14.f);
            float bands=0;
            for(int j=-1;j<=1;++j) {
                float offset=j*(4.4f-1.2f*oblique);
                float dx=brow.x-offset-side*(8.f*lengthwise-6.f);
                float stripe=shade(float2(dx,brow.y+11.f+abs(j)),float2(1.48f-0.64f*lengthwise,6.1f));
                bands=max(bands,stripe);
            }
            float cream=0.60f+0.36f*smoothstep(-17.f,10.f,q.y);
            cream+=0.10f*shade(brow-float2(0,4),float2(16,12));
            cream-=0.09f*(1-smoothstep(0.f,8.f,-dome));
            cream-=0.30f*oblique*smoothstep(0.f,23.f,-side*brow.x);
            cream-=0.19f*bands*smoothstep(-0.48f,0.08f,facing)*(1-curl);
            cream=mix(cream,0.27f+0.22f*shade(q+float2(0,9),float2(22,18)),rearView);
            float3 cheekColor=silver(cream,q,aa);
            float3 earColor=mix(silver(0.5f,q,aa),float3(1.f,0.906f,0.881f),sqrt(apricot));
            float3 headColor=mix(cheekColor,earColor,earSurface*mask(-dome+0.5f,max(2.1f,aa)));
            ink=mix(ink,headColor,mask(skull+min(0.f,q.y+9.f)*0.21f,aa)*visible);
            ink=mix(ink,float3(0.99f,0.97f,0.95f),0.66f*foldedPad);
            ink=mix(ink,float3(0.44f,0.41f,0.43f),0.41f*foldedEdge);
            float darkLid=max(sleepLid,1-act.x);
            if(act.w==-4.f && act.z>10 && act.z<42) { darkLid=1; pupil=0; }
            float3 charcoal=float3(0.083f,0.078f,0.078f);
            ink=mix(ink,charcoal,pupil*visible*mask(skull,aa));
            float3 iris=mix(float3(0.717f,0.763f,0.494f),charcoal,darkLid);
            ink=mix(ink,iris,eye*inFront*mask(skull,aa));
            // Blend the tail from the visible flank. A foreshortened tip
            // must not leave a rectangle of stripes on the back or head.
            float overBack=backView*smoothstep(-12.f,3.f,tailBase);
            overBack*=smoothstep(0.03f,0.38f,tailU)*smoothstep(0.f,6.f,skull);
            // The curled tip passes behind the cheek as the head settles.
            float tailLayer=max(overBack,nearTail*wrap*onFloor)*(1-tucked*mask(skull,aa));
            ink=mix(ink,plume,max(tailLayer,coatTop)*coatEdge);
        } else {
            float warmth=0.27f+0.48f*smoothstep(-17.f,15.f,p.y-belly.y);
            warmth+=0.24f*shade(flank-float2(0,8),float2(16,14));
            warmth+=0.18f*shade(p-chest.xy-float2(0,9),float2(14,18));
            warmth=mix(warmth,0.45f,rearLeg*limbs*smoothstep(0.f,4.f,torso));
            warmth=mix(warmth,0.61f+0.19f*shade(p-chest.xy-float2(0,14),float2(24,17)),foreLeg*limbs);
            // The seated silhouette replaces the standing legs. Light the
            // folded forearms inside it, fading their roots into the chest.
            if(seat>0) {
                float along=14*gait.x;
                float across=8.8f*abs(gait.y);
                float fore=200;
                for(int s=-1;s<=1;s+=2) {
                    float2 wrist=float2(along+across*s,1.8f);
                    float2 shoulder=float2(along*0.83f+across*s,-33.f);
                    fore=min(fore,stroke(mix(p,seatPoint,head.w),shoulder,wrist,8.8f,6.4f));
                }
                float light=seat*smoothstep(-36.f,-9.f,p.y)*front;
                warmth-=0.19f*light*mask(fore-1.8f,4.3f);
                warmth=mix(warmth,0.62f+0.13f*shade(p-float2(along,-20),float2(14,20)),mask(fore,1.3f)*light);
            }
            warmth-=0.17f*front*shade(v-float2(0,13),float2(23,14));
            ink=cinnamon(warmth,flank,aa);
            float tailLight=0.19f+0.34f*shade(p-hip.xy+float2(0,32),float2(35,24));
            tailLight=mix(tailLight,warmth,raisedTail*0.75f*(1-smoothstep(0.f,0.58f,tailU)));
            float3 caramel=cinnamon(tailLight+0.04f*saturate(-tail/4),flank,aa);
            float fade=smoothstep(-2.f,11.f,tailBase);
            ink=mix(ink,caramel,mask(tail,4.4f)*fade*(1-foreLeg*limbs));

            // As the cat settles, keep the bib on the breastbone. The
            // head and curled tail are composited over it in that order.
            float resting=smoothstep(0.f,0.5f,seat+tucked);
            float2 breast=chest.xy+float2(gait.x*(10.f-8.f*tucked),-7.f-12.f*seat+10.f*tucked+8.f*seat*tucked);
            float2 bibPoint=mix(q-float2(10.5f*side,13.6f),p-breast,resting);
            float bib=oval(bibPoint,float2(10.7f,10.4f));
            float2 lightPoint=mix(q-float2(11*side,21),bibPoint-float2(0,7),resting);
            float3 milk=mix(float3(0.87f,0.61f,0.34f),float3(1,0.90f,0.74f),
                             shade(lightPoint,float2(14,12)));
            float bibView=smoothstep(-0.28f,0.f,mix(facing,gait.y,resting))*(1-curl)*(1-rearView);
            float onChest=mask(body+0.45f,aa)*smoothstep(-1.f,2.f,tail);
            ink=mix(ink,milk,mask(bib,aa)*bibView*mix(1.f,onChest,resting));
            float faceLight=0.20f+0.56f*smoothstep(-18.f,16.f,q.y);
            faceLight+=0.19f*shade(q-float2(side*10,10),float2(16,13));
            faceLight=mix(faceLight,0.28f+0.23f*shade(q,float2(22,15)),rearView);
            float3 cheekColor=cinnamon(faceLight,q,aa);
            float3 inner=mix(float3(0.71f,0.344f,0.15f),float3(0.897f,0.573f,0.363f),apricot);
            inner+=cheekColor-cinnamon(faceLight,float2(0),0.8f);
            float3 earColor=mix(cheekColor,inner,0.5f+0.5f*apricot);
            float3 headColor=mix(cheekColor,earColor,earSurface*mask(-dome+0.5f,max(0.7f,aa)));
            float chin=q.y-16.5f-0.005f*q.x*q.x+0.22f*side*q.x;
            headColor=mix(headColor,milk,mask(-chin,aa)*bibView*profileMix*(1-resting));
            ink=mix(ink,headColor,mask(skull,aa)*visible);
            if(supine>0) {
                float inside=mask(d+1.15f,aa);
                ink=mix(ink,float3(0.97f,0.57f,0.26f),0.38f*foldedPad*inside);
                ink=mix(ink,float3(0.32f,0.13f,0.06f),0.55f*foldedEdge*inside);
            }
            ink=mix(ink,float3(0.282f,0.141f,0.068f),pupil*visible*mask(skull,aa));
            ink=mix(ink,float3(0.813f,0.744f,0.332f),eye*inFront*mask(skull,aa));
            float wrapped=smoothstep(-6.f,14.f,flank.y)*f[41].z*nearTail*onFloor;
            ink=mix(ink,caramel,max(wrapped,coatTop)*coatEdge);
        }
    }
    // Fade the mouth with the last visible eye as the face turns away.
    if(act.w==-2.f && faceSight>0) {
        // In the tilted head frame the upper lip stays near the eyes;
        // the jaw lowers and the tongue is revealed from below.
        float jaw=smoothstep(1.2f,5.f,act.z)*(1-smoothstep(19.4f,25.5f,act.z));
        float opacity=smoothstep(1.f,2.f,act.z)*(1-smoothstep(24.f,25.f,act.z));
        float reach=mix(21.5f,16.25f,call);
        float depth=mix(11.2f,13.8f,call);
        float2 lip=q-float2(mix(reach,13.2f,profileMix)*side,mix(depth,10.5f,profileMix));
        float angle=-0.19f*side;
        lip=float2(dot(lip,float2(cos(angle),sin(angle))),dot(lip,float2(-sin(angle),cos(angle))));
        lip.x+=0.68f*side*lip.y;
        float h=0.45f+4.75f*jaw;
        float wLip=(5.8f-2.15f*oblique)*(0.72f+0.28f*jaw);
        float width=wLip*(1.f-0.12f*clamp(lip.y/h,-1.f,1.f));
        float mouth=softOval(lip,float2(width,h),lip.y<0 ? 4.f : 2.2f);
        float tongue=oval(lip-float2(0.3f*side,0.81f*h),float2(0.82f*wLip,0.39f*h));
        float3 pink=mix(float3(0.66f,0.15f,0.21f),float3(1,0.5f,0.55f),mask(tongue,faceAA));
        float2 tooth=float2(abs(lip.x),lip.y+h);
        float fang=stroke(tooth,float2(0.61f*wLip,0),float2(0.47f*wLip,3.25f*jaw),1.f,0.12f);
        pink=mix(pink,float3(1,0.99f,0.96f),mask(fang,faceAA)*smoothstep(0.1f,0.5f,jaw));
        ink=mix(ink,pink,mask(mouth,faceAA)*opacity*faceSight*mask(skull,aa));
    }
    // Eight rounded dashes sit on the forehead, in the same local frame as the eyes.
    if (f[42].z>0) {
        float2 h=q-float2(8*side,-11.4f);
        h.y*=1.16f;
        for (int k=0; k<8; ++k) {
            float phase=k*0.125f;
            float2 dir=float2(sin(6.2831853f*phase),-cos(6.2831853f*phase));
            float brightness=mix(1.f,0.24f,smoothstep(0.02f,1.f,fract(f[42].w-phase)));
            float bar=stroke(h,dir*5.2f,dir*7.9f,1.52f,1.52f);
            ink=mix(ink,float3(brightness),mask(bar,aa)*f[42].z);
        }
    }
    float4 color=float4(0,0,0,min(0.35f,shadow));
    if (f[42].z<0) {
        // Two half a cycle apart, growing and fading as they leave the back.
        float2 anchor=mix(head.xy+float2(29,-3),hip.xy+float2(3,1),nearTail);
        for (int i=0;i<2;++i) {
            float t=fract(f[42].w+0.2f+0.5f*i);
            float alpha=-f[42].z*smoothstep(0.f,0.18f,t)*(1-smoothstep(0.68f,1.f,t));
            float2 z=p-anchor-float2(5.f*t,-29.f-25.f*t);
            z.x+=0.16f*z.y;
            float h=3.3f+4.2f*t;
            float2 a=float2(-0.72f*h,-h), b=float2(0.72f*h,-h);
            float radius=0.8f+0.45f*t;
            float line=min(stroke(z,b,-b,radius,radius),
                       min(stroke(z,a,b,radius,radius),stroke(z,-a,-b,radius,radius)));
            color=mix(color,float4(1),mask(line-1.3f,aa)*alpha*0.76f);
            color=mix(color,float4(0.13f,0.13f,0.13f,1),mask(line,aa)*alpha);
        }
    }
    if(act.w>=0 && act.w<0.62f && strike>0) {
        // Anchor the impression to the floor, even as the wrist recoils.
        float2 ground=p-f[43].zw;
        float pair=min(f[10].w,f[16].w);
        float fade=1-smoothstep(0.07f,0.62f,act.w);
        float contact=shade(ground-float2(0,1.9f),float2(16+8*pair,4.6f));
        color=mix(color,float4(0,0,0,1),0.41f*fade*contact);
        // A dark core and pale keyline keep the strokes legible on either
        // desktop background. Leave the middle clear for the real pointer.
        float spark=200;
        float pixelScale=clamp(view.x,1.f,1.22f);
        for(int k=0;k<7;k++) {
            if(pair==0 && k>=5) break;
            float theta=pair>0 ? -0.27f+0.6136f*k : 3.36f-0.29f*k-0.066f*k*k;
            float2 u=float2(cos(theta),0.59f*sin(theta));
            if(pair==0 && f[43].z>0) u.x=-u.x;
            float2 offset=float2(pair*9.5f*sign(float(3-k)),0);
            float start=11.6f+7*act.w;
            float end=20.f+4*act.w-3.3f*(k%2);
            spark=min(spark,stroke(ground-offset,u*start*pixelScale,u*end*pixelScale,1.28f,0.98f));
        }
        float pulse=fade*smoothstep(6.f,9.f,length(ground));
        color=mix(color,float4(1.f,0.995f,0.96f,1),mask(spark-0.93f,aa)*pulse);
        color=mix(color,float4(0.13f,0.11f,0.09f,1),mask(spark,aa)*pulse);
    }
    float edge=mask(d-2.8f,aa)*0.90f;
    color=mix(color,float4(1,0.997f,0.98f,1),edge);
    color=mix(color,float4(ink,1),mask(d,aa));
    if(act.w < -1) color=expressionMarks(color,p,head.xy,side,facing,act.w,act.z,aa);
    return color;
}
"""#
