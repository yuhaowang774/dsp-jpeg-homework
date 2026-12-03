function value = image_ssim(original,reconstructed)
%IMAGE_SSIM 手写结构相似度，只用基础MATLAB，不依赖图像处理工具箱。
%   VALUE = IMAGE_SSIM(A,B) 在亮度平面上计算 SSIM：11×11 高斯窗（σ=1.5）、
%   常数 C1=(0.01*255)^2、C2=(0.03*255)^2；卷积取 'valid'，只统计完全落在
%   图内的窗口，不补边，因此 1024×1024 输入的 SSIM 图是 1014×1014。
%   彩色输入按 BT.601 权重合成亮度，与 run_color_experiment 的 Y 通道口径一致。
%   PSNR 衡量逐像素误差，SSIM 衡量结构相关性；两者在同体积比较中互为补充：
%   色度下采样在平滑区误差小但结构损失明显，只看 PSNR 会低估它的代价。
a = double(original);
b = double(reconstructed);
assert(isequal(size(a),size(b)),'jpeg:Input','SSIM 输入尺寸必须相同。');
if size(a,3)==3
    a = 0.299*a(:,:,1)+0.587*a(:,:,2)+0.114*a(:,:,3);
    b = 0.299*b(:,:,1)+0.587*b(:,:,2)+0.114*b(:,:,3);
end
radius = 5;
sigma = 1.5;
offset = -radius:radius;
gaussian = exp(-(offset.^2)/(2*sigma^2));
gaussian = gaussian/sum(gaussian);
c1 = (0.01*255)^2;
c2 = (0.03*255)^2;
muA = gaussian_blur(a,gaussian);
muB = gaussian_blur(b,gaussian);
sigmaAA = gaussian_blur(a.*a,gaussian)-muA.^2;
sigmaBB = gaussian_blur(b.*b,gaussian)-muB.^2;
sigmaAB = gaussian_blur(a.*b,gaussian)-muA.*muB;
numerator = (2*muA.*muB+c1).*(2*sigmaAB+c2);
denominator = (muA.^2+muB.^2+c1).*(sigmaAA+sigmaBB+c2);
value = mean(numerator(:)./denominator(:));
end

function result = gaussian_blur(plane,gaussian)
% 可分离高斯卷积：先水平 1×11 再垂直 11×1，避免直接在 1024^2 像素上
% 做 11×11 二维卷积，单次耗时从数百毫秒降到几十毫秒。
rows = conv2(plane,gaussian(:)','valid');
result = conv2(rows,gaussian(:),'valid');
end
