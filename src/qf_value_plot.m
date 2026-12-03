function qf_value_plot(measurements,figurePath)
%QF_VALUE_PLOT QF 性价比实验的答辩图：左 = PSNR–bpp 曲线，右 = SSIM 与 0.95 门槛。
%   QF_VALUE_PLOT(MEASUREMENTS,FIGUREPATH) 接收 qf_value_experiment 产出的表
%   （字段 Quality / BPP / PSNR / SSIM），画两张面板：
%     ① 体积换画质：PSNR 对 bpp 的曲线，标出 QF 80；
%     ② SSIM 对 QF：0.95（视觉无损）与 0.90（可察觉）两条参考线，
%        并用橙点标出第一次跨过 0.95 的档位——这就是“性价比最高”的可执行定义。
%
%   单独调用（只重画不重算编码）：
%     qf_value_plot(readtable('results/qf_value.csv'), ...
%         'results/figures/08_qf_value.png');

quality = measurements.Quality;
bpp = measurements.BPP;
psnr = measurements.PSNR;
ssim = measurements.SSIM;

if ~isfolder(fileparts(figurePath))
    mkdir(fileparts(figurePath));
end

figure('Visible','off','Color','w','Position',[80 80 1240 460]);
tiledlayout(1,2,'Padding','compact','TileSpacing','compact');

nexttile;
plot(bpp,psnr,'-','LineWidth',1.5,'Color',[0.11 0.31 0.85]);
hold on;
atEighty = find(quality==80,1);
if ~isempty(atEighty)
    plot(bpp(atEighty),psnr(atEighty),'o','MarkerSize',9,'LineWidth',2,'Color',[0.92 0.55 0]);
    text(bpp(atEighty)*0.92,psnr(atEighty)+0.7,sprintf('QF 80 · %.2f dB',psnr(atEighty)), ...
        'Color',[0.7 0.33 0],'FontSize',9,'HorizontalAlignment','right');
end
grid on; box off;
xlabel('bpp（每像素比特）'); ylabel('PSNR / dB');
title(sprintf('体积换画质：QF %d→%d',quality(1),quality(end)),'FontWeight','normal');

nexttile;
plot(quality,ssim,'-','LineWidth',1.5,'Color',[0.49 0.23 0.93]);
hold on;
yline(0.95,'--','Color',[0.06 0.46 0.43]);
yline(0.90,'--','Color',[0.58 0.64 0.7]);
atCross = find(ssim>=0.95,1);
if ~isempty(atCross)
    plot(quality(atCross),ssim(atCross),'o','MarkerSize',8,'LineWidth',2,'Color',[0.92 0.55 0]);
    text(quality(atCross)+4,ssim(atCross)-0.012, ...
        sprintf('QF %d：SSIM %.3f',quality(atCross),ssim(atCross)), ...
        'Color',[0.7 0.33 0],'FontSize',9);
end
grid on; box off;
xlabel('质量因子 QF'); ylabel('SSIM（1 = 与原始完全相同）');
title('跨过 0.95 就没必要再加体积','FontWeight','normal');
text(quality(end)*0.55,0.955,'0.95 视觉无损','Color',[0.06 0.46 0.43],'FontSize',9);
text(quality(end)*0.55,0.905,'0.90 可察觉','Color',[0.45 0.5 0.56],'FontSize',9);

exportgraphics(gcf,figurePath,'Resolution',150);
close(gcf);
end
