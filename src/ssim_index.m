function value = ssim_index(original, reconstructed)
%SSIM_INDEX 手写结构相似性（Wang et al. 2004），不依赖图像处理工具箱。
%   VALUE = SSIM_INDEX(A,B) 对两幅同尺寸彩色图先取 BT.601 亮度面，
%   再用 11×11、σ=1.5 的高斯窗逐点计算 SSIM，返回所有窗口的平均值。
%   常数取 C1=(0.01·255)²、C2=(0.03·255)²，与公开实现（skimage / MATLAB ssim）一致。
%
%   为什么不用 ssim()：项目坚持“只用基础 MATLAB”，ssim 属于 Image Processing Toolbox。

assert(isequal(size(original),size(reconstructed)),'jpeg:Input','SSIM 需要两幅同尺寸图像。');
a = double(original);
b = double(reconstructed);
if size(a,3)==3
    lumaA = 0.299*a(:,:,1)+0.587*a(:,:,2)+0.114*a(:,:,3);
    lumaB = 0.299*b(:,:,1)+0.587*b(:,:,2)+0.114*b(:,:,3);
else
    lumaA = a;
    lumaB = b;
end

radius = 5;
sigma = 1.5;
grid = -radius:radius;
kernel = exp(-(grid.^2)/(2*sigma^2));
kernel = kernel/sum(kernel);
% 11×11 高斯窗可分离：先横后竖，比整核卷积快一个量级
blur = @(plane) conv2(conv2(plane,kernel,'valid'),kernel','valid');

C1 = (0.01*255)^2;
C2 = (0.03*255)^2;

meanA = blur(lumaA);
meanB = blur(lumaB);
meanAA = blur(lumaA.^2);
meanBB = blur(lumaB.^2);
meanAB = blur(lumaA.*lumaB);

varianceA = meanAA-meanA.^2;
varianceB = meanBB-meanB.^2;
covariance = meanAB-meanA.*meanB;

numerator = (2*meanA.*meanB+C1).*(2*covariance+C2);
denominator = (meanA.^2+meanB.^2+C1).*(varianceA+varianceB+C2);
value = mean(numerator(:)./denominator(:));
end
