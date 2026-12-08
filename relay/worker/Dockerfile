FROM python:3.12-alpine
RUN apk add --no-cache ffmpeg
WORKDIR /app
COPY relay.py .
USER nobody
EXPOSE 9000
CMD ["python", "-u", "relay.py"]
