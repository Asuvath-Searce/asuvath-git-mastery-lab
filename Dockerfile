# ---- Build stage ----
FROM python:3.13-slim-trixie AS build
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --target /app/site-packages -r requirements.txt

# ---- Runtime stage: distroless, non-root ----
FROM gcr.io/distroless/python3-debian13:nonroot
WORKDIR /app
COPY --from=build /app/site-packages /app/site-packages
COPY app.py .
ENV PYTHONPATH=/app/site-packages
EXPOSE 8080
USER nonroot:nonroot
CMD ["app.py"]
