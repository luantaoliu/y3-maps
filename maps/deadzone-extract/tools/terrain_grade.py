"""将厘米高度网格投影到各区域的坡度上限。"""
import heapq
import math


def limit_slopes(heights, width, spacing_cm, degrees):
    # 每个三角面的两个正交分量各限制为 tan(angle)/√2，兼容两种对角线剖分。
    limits = [math.floor(spacing_cm*math.tan(math.radians(d))/math.sqrt(2)) for d in degrees]
    def lower(values):
        queue = [(v,i) for i,v in enumerate(values)]
        heapq.heapify(queue)
        while queue:
            v,i = heapq.heappop(queue)
            if values[i]!=v:
                continue
            for j in (i-width,i+width,i-1,i+1):
                if not 0<=j<len(values) or (abs(i-j)==1 and i//width!=j//width):
                    continue
                bound = v+min(limits[i],limits[j])
                if values[j]>bound:
                    values[j]=bound
                    heapq.heappush(queue,(bound,j))
        return values
    # 上、下包络取中点，防止只削峰导致整座山越来越低。
    low = lower(heights.copy())
    high = lower([-h for h in heights])
    return [(a-b)//2 for a,b in zip(low,high)]
